import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

/// Last-resort embed resolver. Some player pages generate their ticket in JS
/// after load, so there is no meta tag in the raw HTML. A hidden WebView runs
/// the page and reports media requests back to Dart; playback itself stays
/// native (the WebView is never shown to the user).
final class WebViewEmbedProbe {
  WebViewEmbedProbe._();

  static final WebViewEmbedProbe instance = WebViewEmbedProbe._();

  static const String fetchChannelName = 'ltWebFetch';

  static const Set<String> _forbiddenFetchHeaders = <String>{
    'user-agent',
    'referer',
    'origin',
    'host',
    'cookie',
    'accept-encoding',
    'content-length',
  };

  WebViewController? _controller;
  Completer<void>? _ready;
  String? lastError;
  int _nextRequestId = 0;
  String? _loadedOrigin;
  final Map<String, Completer<Map<String, Object?>>> _pendingRequests =
      <String, Completer<Map<String, Object?>>>{};

  void attach(WebViewController controller) {
    _controller = controller;
    _ready = Completer<void>();
    lastError = null;
  }

  /// Called by the JavaScript channel with a completed browser fetch.
  void onFetchMessage(String message) {
    try {
      final decoded = jsonDecode(message);
      if (decoded is! Map) return;
      final id = decoded['id']?.toString();
      if (id == null) return;
      final completer = _pendingRequests.remove(id);
      if (completer == null || completer.isCompleted) return;
      completer.complete(Map<String, Object?>.from(decoded));
    } catch (_) {}
  }

  void markReady() {
    if (_ready != null && !_ready!.isCompleted) _ready!.complete();
  }

  void markFailed(String reason, {bool mainFrame = true}) {
    // A failed tracker/ad subresource must not be mistaken for a failed page —
    // it produces stale errors and spurious HTTP fallbacks.
    if (mainFrame) lastError = reason;
  }

  void detach(WebViewController controller) {
    if (!identical(_controller, controller)) return;
    _controller = null;
    _ready = null;
  }

  /// Resolves sealed tokens (Hoofoot `r2s:`/`us:`) by running the page's
  /// own `HFEnc.checkedGet('/api/resolve?...')` in the hidden WebView, so
  /// the browser mints the Cloudflare Turnstile token itself. Returns the
  /// decoded `{"ids": [...], "urls": [...]}` payload or null.
  Future<Map<String, Object?>?> resolveSeals(
    String pageUrl,
    List<String> seals,
  ) async {
    final controller = _controller;
    if (controller == null) {
      lastError = 'webview-not-attached';
      return null;
    }
    if (seals.isEmpty) return const <String, Object?>{};
    final rSeals = <String>[
      for (final seal in seals)
        if (seal.startsWith('r2s:')) seal.substring(4),
    ];
    final uSeals = <String>[
      for (final seal in seals)
        if (seal.startsWith('us:')) seal.substring(3),
    ];
    final parts = <String>[
      if (rSeals.isNotEmpty) 'r=${rSeals.join(',')}',
      if (uSeals.isNotEmpty) 'u=${uSeals.join(',')}',
    ];
    if (parts.isEmpty) return const <String, Object?>{};
    final path = '/api/resolve?${parts.join('&')}';

    lastError = null;
    final ready = Completer<void>();
    _ready = ready;
    try {
      await controller.loadRequest(Uri.parse(pageUrl));
      await ready.future.timeout(const Duration(seconds: 12));
    } catch (error) {
      lastError = 'resolve page-load: $error';
      return null;
    }

    final id = 'hf${_nextRequestId++}';
    final completer = Completer<Map<String, Object?>>();
    _pendingRequests[id] = completer;
    try {
      await controller.runJavaScript(
        '(async function () {'
        'try {'
        '  try { document.body && document.body.dispatchEvent(new MouseEvent("click", {bubbles: true})); } catch (e) {}'
        '  var deadline = Date.now() + 8000;'
        '  while ((!window.HFEnc || !window.HFEnc.checkedGet) && Date.now() < deadline) {'
        '    await new Promise(function (res) { setTimeout(res, 250); });'
        '  }'
        '  if (!window.HFEnc || !window.HFEnc.checkedGet) {'
        '    try {'
        '      await new Promise(function (res, rej) {'
        '        var s = document.createElement("script");'
        '        s.src = "https://hoofoot.net/vendor/hf-enc.js";'
        '        s.onload = function () { res(); };'
        '        s.onerror = function (e) { rej(e); };'
        '        document.head.appendChild(s);'
        '      });'
        '    } catch (e) {}'
        '    var deadline2 = Date.now() + 8000;'
        '    while ((!window.HFEnc || !window.HFEnc.checkedGet) && Date.now() < deadline2) {'
        '      await new Promise(function (res) { setTimeout(res, 250); });'
        '    }'
        '  }'
        '  var path = ${jsonEncode(path)};'
        '  var r;'
        '  if (window.HFEnc && window.HFEnc.checkedGet) {'
        '    r = await window.HFEnc.checkedGet(path);'
        '  } else {'
        '    throw new Error("HFEnc.checkedGet not available on page");'
        '  }'
        '  window.ltWebFetch.postMessage(JSON.stringify({'
        '    id: ${jsonEncode(id)}, status: 200,'
        '    body: btoa(unescape(encodeURIComponent(JSON.stringify(r))))'
        '  }));'
        '} catch (e) {'
        '  window.ltWebFetch.postMessage(JSON.stringify({id: ${jsonEncode(id)}, error: String(e)}));'
        '}'
        '})();',
      );
      final result = await completer.future.timeout(
        const Duration(seconds: 30),
      );
      if (result['error'] != null) {
        lastError = 'resolveSeals: ${result['error']}';
        return null;
      }
      final bodyB64 = result['body']?.toString() ?? '';
      if (bodyB64.isEmpty) return null;
      final decoded = jsonDecode(utf8.decode(base64Decode(bodyB64)));
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      if (map['ids'] == null && map['urls'] == null && map['error'] != null) {
        lastError = 'resolveSeals: ${map['error']}';
        return null;
      }
      return map;
    } on TimeoutException catch (_) {
      _pendingRequests.remove(id);
      lastError = 'resolveSeals timeout for $pageUrl';
      return null;
    } catch (error) {
      _pendingRequests.remove(id);
      lastError = 'resolveSeals: $error';
      return null;
    }
  }

  Future<Map<String, Object?>> probe(String url) async {
    final controller = _controller;
    if (controller == null) {
      lastError = 'webview-not-attached';
      return const <String, Object?>{};
    }
    // Never carry a previous page's error into this probe: callers use
    // lastError to decide whether the HTTP fallback actually helped.
    lastError = null;
    final ready = Completer<void>();
    _ready = ready;
    try {
      await controller.loadRequest(Uri.parse(url));
      await ready.future.timeout(const Duration(seconds: 10));
    } catch (error) {
      lastError = 'page-load: $error';
    }
    // Some networks intercept TLS with a cert the WebView doesn't trust.
    // Retry the same page over plain HTTP before giving up on the embed.
    final failure = lastError ?? '';
    if (url.startsWith('https://') &&
        (failure.contains('SSL') ||
            failure.contains('CERT') ||
            failure.contains('ERR_PROXY') ||
            failure.contains('ERR_TUNNEL'))) {
      return await probe(url.replaceFirst('https://', 'http://'));
    }
    try {
      final raw = await controller.runJavaScriptReturningResult(_script);
      final text = raw is String ? raw : jsonEncode(raw);
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (error) {
      lastError = 'script: $error';
    }
    return const <String, Object?>{};
  }

  /// Performs a GET through Chromium's own HTTP stack. This is the key piece:
  /// CDNs that 403 Dart/ExoPlayer because of their TLS fingerprint accept the
  /// WebView's Chrome fingerprint, cookies and redirect behaviour.
  Future<Map<String, Object?>?> httpFetch(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(seconds: 15),
    // Endpoints that answer `Access-Control-Allow-Origin: *` reject a
    // credentialed CORS read. Providers whose tokens are not cookie-bound
    // pass 'same-origin' so the response body stays readable.
    String credentials = 'include',
    String? userAgent,
  }) async {
    final controller = _controller;
    if (controller == null) {
      lastError = 'webview-not-attached';
      return null;
    }
    if (userAgent == null) {
      return _httpFetchInner(
        url,
        headers: headers,
        timeout: timeout,
        credentials: credentials,
      );
    }
    // Fetch headers such as User-Agent are forbidden in browser JS and are
    // silently ignored. The WebView's own UA is what the CDN fingerprints.
    try {
      await controller.setUserAgent(userAgent);
      return await _httpFetchInner(
        url,
        headers: headers,
        timeout: timeout,
        credentials: credentials,
      );
    } finally {
      await controller.setUserAgent(null);
    }
  }

  Future<Map<String, Object?>?> _httpFetchInner(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(seconds: 15),
    String credentials = 'include',
  }) async {
    final controller = _controller;
    if (controller == null) {
      lastError = 'webview-not-attached';
      return null;
    }
    final id = 'f${_nextRequestId++}';
    final completer = Completer<Map<String, Object?>>();
    _pendingRequests[id] = completer;
    try {
      // Navigate to the provider origin so the browser sends the correct
      // Referer automatically and CORS sees a real document origin.
      final referer = headers['Referer'];
      if (referer != null) {
        final origin = Uri.tryParse(referer)?.origin;
        if (origin != null && origin != _loadedOrigin) {
          final ready = Completer<void>();
          _ready = ready;
          await controller.loadRequest(Uri.parse(origin));
          try {
            await ready.future.timeout(const Duration(seconds: 6));
          } catch (_) {}
          _loadedOrigin = origin;
        }
      }
      // Re-inject after every navigation — page JS state is not preserved.
      await controller.runJavaScript(_fetchBootstrap);
      // Browsers forbid fetch() from setting these headers; passing them in
      // JavaScript can make Android WebView throw "TypeError: Failed to fetch".
      // The browser supplies its own Origin/Referer from the document URL.
      final jsHeaders = <String, String>{
        for (final entry in headers.entries)
          if (!_forbiddenFetchHeaders.contains(entry.key.toLowerCase()))
            entry.key: entry.value,
      };
      await controller.runJavaScript(
        'window.__ltWebFetch(${jsonEncode(id)}, ${jsonEncode(url)}, '
        '${jsonEncode(headers['Referer'] ?? '')}, ${jsonEncode(jsHeaders)}, '
        '${jsonEncode(credentials)});',
      );
      final result = await completer.future.timeout(timeout);
      if (result['error'] != null) {
        lastError = 'webFetch: ${result['error']}';
        if (lastError!.contains('SSL') && url.startsWith('https://')) {
          return await _httpFetchInner(
            url.replaceFirst('https://', 'http://'),
            headers: headers,
            timeout: timeout,
            credentials: credentials,
          );
        }
        return null;
      }
      return result;
    } on TimeoutException catch (_) {
      _pendingRequests.remove(id);
      lastError = 'webFetch timeout for $url';
      return null;
    } catch (error) {
      _pendingRequests.remove(id);
      lastError = 'webFetch: $error';
      return null;
    }
  }

  static const String _fetchBootstrap = r'''
(function () {
  if (window.__ltWebFetch) return;
  window.__ltWebFetch = function (id, url, referer, headers, credentials) {
    (async function () {
      try {
        if (referer) { try { history.replaceState({}, '', referer); } catch (e) {} }
        var response = await fetch(url, {
          method: 'GET',
          headers: headers,
          credentials: credentials || 'include',
          cache: 'no-store'
        });
        var buffer = await response.arrayBuffer();
        var bytes = new Uint8Array(buffer);
        var binary = '';
        for (var i = 0; i < bytes.length; i += 8192) {
          binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
        }
        var contentType = response.headers.get('content-type') || '';
        var contentRange = response.headers.get('content-range') || '';
        window.ltWebFetch.postMessage(JSON.stringify({
          id: id,
          status: response.status,
          contentType: contentType,
          contentRange: contentRange,
          body: btoa(binary),
          finalUrl: response.url || url
        }));
      } catch (error) {
        try {
          window.ltWebFetch.postMessage(JSON.stringify({id: id, error: String(error)}));
        } catch (ignored) {}
      }
    })();
  };
})()
''';

  static const String _script = r'''
(function () {
  var urls = [];
  try {
    performance.getEntriesByType('resource').forEach(function (e) {
      if (/m3u8|\/p\/[0-9a-f]{8,}/i.test(e.name)) urls.push(e.name);
    });
  } catch (e) {}
  var html = '';
  try { html = document.documentElement.outerHTML; } catch (e) {}
  var tk = null;
  var m = html.match(/<meta[^>]+name=["']tk["'][^>]+content=["']([^"']+)/i);
  if (m) tk = m[1];
  var direct = null;
  var d = html.match(/https?:\/\/[^"'\s<>]+\.m3u8[^"'\s<>]*/);
  if (d) direct = d[0];
  return JSON.stringify({tk: tk, urls: urls, direct: direct});
})()
''';
}
