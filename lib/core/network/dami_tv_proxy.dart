import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import '../../core/constants/source_endpoints.dart';
import '../../domain/services/resolvers/webview_embed_resolver.dart';

/// Local loopback HLS relay.
///
/// AK47 works because it gives ExoPlayer a plain, untokened URL: every request
/// carries the same static headers and no cookies are required. DamiTV and a
/// few other providers hand out signed URLs whose playlist, key and segments
/// are each authorised differently. ExoPlayer cannot express that, so this
/// relay owns the upstream requests and exposes a stable localhost URL that
/// behaves like AK47 from the player's point of view.
///
/// Unlike the previous implementation, this one:
///  * gives every rewritten URL its own route (no master-variant confusion),
///  * distinguishes master from media playlists,
///  * follows redirects manually and resolves relative URIs against the FINAL
///    URL,
///  * carries cookies and refreshes expired tokens on every hop,
///  * forwards Range/206 and the upstream content type,
///  * unwraps PNG/WebP-wrapped MPEG-TS segments when needed.
final class DamiTvProxy {
  static final DamiTvProxy instance = DamiTvProxy._();

  DamiTvProxy._();

  static const String _site = 'https://ondemand.st';
  static const String _tokenUrl = SourceEndpoints.damiTvToken;
  // DamiTV's edge fingerprints the browser version. Chrome 131 is now
  // rejected with nginx 403; Chrome 152 (the current stable browser) is
  // accepted for /c/ playlists when the matching client hints are present.
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/152.0.7977.167 Safari/537.36';

  /// DamiTV's current and legacy hosts. The API and token now live on
  /// ondemand.st; media still comes from messi.damitv.st.
  static bool isDamiUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'damitv.st' ||
        host.endsWith('.damitv.st') ||
        host == 'ondemand.st' ||
        host.endsWith('.ondemand.st') ||
        host == 'ondemand.to' ||
        host.endsWith('.ondemand.to') ||
        host == '90minutes.pro' ||
        host.endsWith('.90minutes.pro');
  }

  static const Duration _manifestTtl = Duration(seconds: 3);
  static const Duration _negativeTtl = Duration(seconds: 15);

  HttpServer? _server;
  int _nextId = 0;
  int _cachedSegmentBytes = 0;
  static const int _maxCachedSegmentBytes = 96 * 1024 * 1024;

  void _storeSegmentBytes(_RelayRoute route, Uint8List bytes) {
    _cachedSegmentBytes -= route.cachedBytes?.length ?? 0;
    route.cachedBytes = bytes;
    _cachedSegmentBytes += bytes.length;
    if (_cachedSegmentBytes > _maxCachedSegmentBytes) {
      // Evict oldest routes' segments first (insertion order), keeping
      // the just-stored route; overlapping re-requests near the live
      // edge still hit within the retained window.
      for (final other in _routes.values) {
        if (_cachedSegmentBytes <= _maxCachedSegmentBytes) break;
        final cached = other.cachedBytes;
        if (cached != null && !identical(other, route)) {
          _cachedSegmentBytes -= cached.length;
          other.cachedBytes = null;
        }
      }
    }
  }

  String? _tk;
  int _expires = 0;
  final Map<String, _RelayRoute> _routes = <String, _RelayRoute>{};

  // Live players reload manifests every 2-6s. A short TTL plus in-flight
  // coalescing removes repeated TLS handshakes and the resulting stalls.
  final Map<String, _CachedManifest> _manifestCache =
      <String, _CachedManifest>{};
  final Map<String, Future<String>> _manifestInflight =
      <String, Future<String>>{};
  final Map<String, _NegativeEntry> _negativeCache = <String, _NegativeEntry>{};
  DateTime? _lastForceMint;

  // Diagnostics only: which token the last served hop actually carried.
  String? _activeTokenSource;
  int? _activeTokenExpiry;

  bool get isRunning => _server != null;
  int get tokenExpires => _expires;

  /// Human-readable freshness of the token used by the last relay hop.
  String? get tokenDiagnostics {
    final source = _activeTokenSource;
    final expiry = _activeTokenExpiry;
    if (source == null || expiry == null || expiry <= 0) return null;
    final remaining = expiry - nowSeconds;
    final state = remaining > 0
        ? '$remaining s remaining'
        : 'EXPIRED ${-remaining} s ago';
    return '$source, $state (e=$expiry)';
  }

  static int get nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// Last upstream failure seen by the relay, surfaced in playback diagnostics.
  String? lastError;

  /// Last upstream request (URL, status, byte count) for detailed logs.
  String? lastRequest;

  /// Outcome of the last segment unwrap, surfaced in playback diagnostics.
  String? lastSegment;

  /// Timing and size of the last served hop, for diagnosing buffering.
  String? lastTiming;

  /// Upstream final URL and content type, for diagnosing redirects/HTML errors.
  String? lastFinalUrl;
  String? lastContentType;

  /// Count of requests for routes that no longer exist (evicted/mismatched).
  int missingRouteCount = 0;

  Future<String> start() async {
    final existing = _server;
    if (existing != null) return 'http://127.0.0.1:${existing.port}';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
    _server = server;
    return 'http://127.0.0.1:${server.port}';
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// Replaces an upstream playlist with a local URL ending in `.m3u8`.
  /// Media3 picks its source type from the path extension; without the suffix
  /// it treats the relay output as generic bytes and reports "Source error".
  Future<String> wrap(
    String url, {
    Map<String, String>? headers,
    bool damiTv = false,
  }) async {
    final base = await start();
    // Diagnostics are a single global slot; without clearing them here, a new
    // source's failure log inherits the previous source's relay segment /
    // upstream error (e.g. a DamiTV segment line on a CrexiFy failure).
    lastError = null;
    lastRequest = null;
    lastSegment = null;
    lastTiming = null;
    lastFinalUrl = null;
    lastContentType = null;
    final id = 'r${_nextId++}';
    _routes[id] = _RelayRoute(
      url: url,
      headers: headers == null || headers.isEmpty
          ? <String, String>{'User-Agent': _ua}
          : Map<String, String>.from(headers),
      damiTv: damiTv,
    );
    // A live playlist registers a new route for every segment on every
    // refresh (10+ every few seconds). Evicting routes merely because they are
    // not active at that instant deletes URLs the player still intends to
    // request a moment later — it plays, buffers, then dies with "Source
    // error". Keep recent routes and only drop ones older than the window.
    if (_routes.length > 1024) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 5));
      _routes.removeWhere(
        (key, route) =>
            key != id &&
            !_activeIds.contains(key) &&
            route.created.isBefore(cutoff),
      );
    }
    return '$base/$id.m3u8';
  }

  final Set<String> _activeIds = <String>{};

  Future<void> _handle(HttpRequest request) async {
    final rawId = request.uri.pathSegments.isEmpty
        ? ''
        : request.uri.pathSegments.first;
    // Media3 needs a file extension to infer the source type; strip it here.
    final id = rawId.replaceFirst(RegExp(r'\.(m3u8|ts|key)$'), '');
    final route = _routes[id];
    if (route == null) {
      // A 404 here means the player asked for a URL from a playlist we served
      // earlier but the route is gone. It is the classic "plays, buffers,
      // then dies" signature and was previously completely invisible.
      missingRouteCount++;
      lastError =
          'unknown relay route /$id (${request.method}); '
          '${_routes.length} routes retained';
      lastRequest = '${request.method} /$id -> 404 missing route';
      lastTiming = null;
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    _activeIds.add(id);
    final started = DateTime.now();
    try {
      await _serve(request, route);
    } catch (error) {
      lastError = '$error';
      request.response.statusCode = HttpStatus.badGateway;
      request.response.headers.set('X-Relay-Error', '$error');
    } finally {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      lastTiming =
          '$id ${request.uri.pathSegments.isEmpty ? '' : request.uri.pathSegments.first}: '
          '${elapsed}ms upstream+decode';
      _activeIds.remove(id);
      await request.response.close();
    }
  }

  Future<void> _serve(HttpRequest request, _RelayRoute route) async {
    Completer<String>? manifestLoader;
    String? manifestKey;
    try {
      await _serveInner(request, route, (key, completer) {
        manifestKey = key;
        manifestLoader = completer;
      });
    } finally {
      if (manifestKey != null) {
        final loader = manifestLoader;
        if (loader != null && !loader.isCompleted) {
          loader.completeError(StateError('manifest load interrupted'));
        }
        _manifestInflight.remove(manifestKey);
      }
    }
  }

  Future<void> _serveInner(
    HttpRequest request,
    _RelayRoute route,
    void Function(String, Completer<String>) registerManifest,
  ) async {
    var upstream = route.url;
    final headers = <String, String>{...route.headers};
    final upstreamHost = Uri.tryParse(upstream)?.host.toLowerCase() ?? '';
    // TikTok CDN serves the disguised TS segments and rejects any DamiTV
    // Referer/Origin outright (reference: pull.ts isTikTokHost strips both).
    final isTikTok =
        upstreamHost.contains('tiktokcdn') ||
        upstreamHost.endsWith('tiktok.com');
    if (route.damiTv) {
      headers['User-Agent'] = _ua;
      if (isTikTok) {
        headers.remove('Referer');
        headers.remove('Origin');
      } else {
        // The reference client sends the site origin for DamiTV playlists,
        // never the edge host's own origin. The edge also checks the browser
        // client hints alongside the Chrome 152 UA.
        headers['Referer'] = '$_site/';
        headers['Origin'] = _site;
        headers['Accept-Language'] = 'en-US';
        headers['sec-ch-ua'] = '"Not?A_Brand";v="24", "Chromium";v="152"';
        headers['sec-ch-ua-mobile'] = '?0';
        headers['sec-ch-ua-platform'] = '"Windows"';
        headers['Sec-Fetch-Dest'] = 'empty';
        headers['Sec-Fetch-Mode'] = 'cors';
        headers['Sec-Fetch-Site'] = 'cross-site';
      }
    }
    final upstreamUri = Uri.tryParse(upstream);
    final channelPath = upstreamUri?.path.startsWith('/c/') ?? false;
    if (route.damiTv && isDamiUrl(upstream)) {
      if (channelPath) {
        // /c/ channels are keyed on `ct` from /papi/ch-token, never the
        // hls-token used by /dl/ and /live-hls/ feeds.
        final fresh = await channelToken();
        if (fresh != null) {
          upstream = _withChannelToken(
            _stripToken(upstream),
            fresh.token,
            fresh.expiry,
          );
        }
      } else {
        final tk = await token();
        if (tk != null && !upstream.contains('tk=')) {
          upstream = _withToken(upstream, tk, _expires);
        }
      }
    }
    // Record which token this hop actually carries, for playback diagnostics.
    final usedUri = Uri.tryParse(upstream);
    if (usedUri != null &&
        (usedUri.queryParameters['ct']?.isNotEmpty ?? false)) {
      _activeTokenSource = 'ch-token';
      _activeTokenExpiry = int.tryParse(usedUri.queryParameters['e'] ?? '');
    } else if (usedUri != null &&
        (usedUri.queryParameters['tk']?.isNotEmpty ?? false)) {
      _activeTokenSource = 'extract-url';
      _activeTokenExpiry = int.tryParse(usedUri.queryParameters['e'] ?? '');
    } else if (_tk != null) {
      _activeTokenSource = 'hls-token';
      _activeTokenExpiry = _expires;
    }
    final range = request.headers.value('range');
    final playlistRequest =
        request.uri.path.endsWith('.m3u8') ||
        upstream.toLowerCase().contains('.m3u8');

    Completer<String>? myLoader;
    if (playlistRequest) {
      final cacheKey = '$upstream|${route.damiTv}';
      void respondCached(String body, String note) {
        final bytes = utf8.encode(body);
        lastRequest =
            '${request.method} '
            '${Uri.tryParse(upstream)?.host ?? upstream} '
            '${Uri.tryParse(upstream)?.path ?? ''} -> $note';
        lastError = null;
        _respondBytes(
          request,
          bytes,
          'application/vnd.apple.mpegurl',
          _Fetched(
            status: 200,
            bytes: bytes,
            text: body,
            contentType: 'application/vnd.apple.mpegurl',
            finalUrl: upstream,
            cookies: '',
            contentRange: '',
          ),
          force200: true,
        );
      }

      final cached = _manifestCache[cacheKey];
      if (cached != null &&
          DateTime.now().difference(cached.at) < _manifestTtl) {
        respondCached(cached.body, 'manifest cache hit');
        return;
      }
      final negative = _negativeCache[cacheKey];
      if (negative != null &&
          DateTime.now().difference(negative.at) < _negativeTtl) {
        final bytes = utf8.encode(negative.body);
        lastRequest =
            'GET ${Uri.tryParse(upstream)?.host ?? upstream} '
            '${Uri.tryParse(upstream)?.path ?? ''} -> '
            'negative cache HTTP ${negative.status}';
        _respondBytes(
          request,
          bytes,
          'text/plain',
          _Fetched(
            status: negative.status,
            bytes: bytes,
            text: negative.body,
            contentType: 'text/plain',
            finalUrl: upstream,
            cookies: '',
            contentRange: '',
          ),
        );
        return;
      }
      final pending = _manifestInflight[cacheKey];
      if (pending != null) {
        respondCached(await pending, 'coalesced manifest');
        return;
      }
      // Publish the loader BEFORE the upstream fetch so concurrent player
      // polls share this one fetch+rewrite instead of starting their own.
      myLoader = Completer<String>();
      // A failed fetch completes this with an error. Attach a no-op handler
      // so a lone fetch with no coalesced waiter is not an unhandled error.
      myLoader.future.catchError((Object _) => '');
      _manifestInflight[cacheKey] = myLoader.future;
      registerManifest(cacheKey, myLoader);
    }
    // A Range on a playlist makes some CDNs return a partial manifest. On
    // DamiTV segments a ranged fetch returns a truncated PNG/WEBP that cannot
    // be unwrapped, so pull the whole body for those hops instead.
    if (range != null &&
        range.isNotEmpty &&
        !playlistRequest &&
        !route.damiTv) {
      headers['Range'] = range;
    }
    headers['Accept-Encoding'] = 'identity';
    if (route.cookies.isNotEmpty) headers['Cookie'] = route.cookies;

    // Segments run 2-9 MB per 4-second slice. Pushing that through WebView's
    // base64 JS channel starves Media3's buffer, so try Dart HTTP for every
    // segment hop and keep the browser TLS path as fallback (playlists still
    // need it: their tokens are bound to the client that minted them).
    Future<_Fetched> fetchHop(String url, Map<String, String> h) async {
      if (!playlistRequest && !isTikTok) {
        try {
          final direct = await _fetch(url, h);
          if (direct.status >= 200 && direct.status < 300) return direct;
        } catch (_) {}
      }
      // messi's /c/ playlist gate rejects non-browser TLS fingerprints
      // (Dart and curl both get nginx 403), so channel playlists always go
      // through the WebView's Chromium stack.
      final channel = Uri.tryParse(url)?.path.startsWith('/c/') ?? false;
      if (isDamiUrl(url)) {
        // Chrome 152 UA + matching client hints were verified to return a 200
        // playlist from a plain Dart HTTP client. Try that first so a WebView
        // CORS failure ("TypeError: Failed to fetch") cannot block playback.
        if (channel) {
          try {
            final viaDart = await _fetch(url, h);
            if (viaDart.status >= 200 && viaDart.status < 300) return viaDart;
          } catch (_) {}
        } else {
          final viaDart = await _fetchMessiWithDartToken(url, h);
          // Keep an explicit upstream refusal (404/410/403) instead of
          // replacing it with a WebView error. Those statuses are definitive,
          // so the player can suppress the dead source.
          if (viaDart != null && viaDart.status > 0) return viaDart;
        }
        // Channel playlists answer `Access-Control-Allow-Origin: *`, which a
        // credentialed CORS read rejects; their token lives in the query, so
        // there are no cookies to send.
        return await _fetch(
          url,
          h,
          useBrowser: true,
          credentials: channel ? 'same-origin' : 'include',
          userAgent: channel ? _ua : null,
        );
      }
      final viaBrowser = await _fetch(url, h, useBrowser: true);
      return viaBrowser.status > 0 ? viaBrowser : await _fetch(url, h);
    }

    // Record the hop before fetching so a hanging segment is visible in the
    // diagnostics instead of showing the previous successful request.
    lastRequest =
        '${request.method} ${Uri.tryParse(upstream)?.host ?? upstream} '
        '${Uri.tryParse(upstream)?.path ?? ''} -> pending';
    var result = await fetchHop(upstream, headers);
    if ((result.status == 0 || result.status == 403 || result.status == 503) &&
        route.damiTv &&
        isDamiUrl(upstream)) {
      // Re-mint a fresh ch-token on a denied /c/ response. The generic
      // /papi/hls-token is for a different feed path and is not valid for
      // these channel playlists.
      if (Uri.tryParse(upstream)?.path.startsWith('/c/') ?? false) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        final fresh = await channelToken(force: true);
        if (fresh != null) {
          upstream = _withChannelToken(
            _stripToken(upstream),
            fresh.token,
            fresh.expiry,
          );
          result = await fetchHop(upstream, headers);
        }
      }
      // Some signed edge nodes reject any Referer. Retry once with the UA
      // alone before surfacing the 403.
      if (result.status == 403 || result.status == 503) {
        final bare = <String, String>{...headers}
          ..remove('Referer')
          ..remove('Origin');
        result = await fetchHop(upstream, bare);
      }
      // Last resort: the reference client resolves /c/ channels on the site
      // origin, not the CDN host. One rethrow there lets the edge redirect and
      // re-authorise the same token instead of failing on messi directly.
      if (result.status == 403 || result.status == 503) {
        final alternate = alternateDamiChannelUrl(upstream);
        if (alternate != null) {
          upstream = alternate;
          result = await fetchHop(upstream, headers);
        }
      }
    }
    lastRequest =
        '${request.method} ${Uri.tryParse(upstream)?.host ?? upstream} '
        '${Uri.tryParse(upstream)?.path ?? ''} -> HTTP ${result.status}, '
        '${result.bytes.length} bytes';
    lastFinalUrl = result.finalUrl.isEmpty ? upstream : result.finalUrl;
    lastContentType = result.contentType;
    final succeeded = result.status >= 200 && result.status < 300;
    if (!succeeded) {
      lastError = result.status == 0
          ? 'WebView: ${result.text.length > 200 ? result.text.substring(0, 200) : result.text}'
          : 'HTTP ${result.status} from ${Uri.tryParse(upstream)?.host ?? upstream}: '
                '${result.text.length > 160 ? result.text.substring(0, 160) : result.text}';
      // Never rewrite/cache an upstream error page as a valid manifest. The
      // edge answers 403 with an HTML body but a mpegurl Content-Type, which
      // previously became a fake HTTP 200 playlist in the player.
      if (playlistRequest && myLoader != null && !myLoader.isCompleted) {
        myLoader.completeError(
          Exception(
            result.status == 0 ? result.text : 'upstream HTTP ${result.status}',
          ),
        );
      }
      if (playlistRequest && (result.status == 404 || result.status == 410)) {
        _negativeCache['$upstream|${route.damiTv}'] = _NegativeEntry(
          result.status,
          result.text,
          DateTime.now(),
        );
      }
    } else {
      lastError = null;
    }
    route.cookies = _mergeCookies(route.cookies, result.cookies);
    if (result.cookies.isNotEmpty) headers['Cookie'] = route.cookies;

    if (result.status == 0) {
      // A failed WebView fetch has no HTTP status. Never pass 0 to
      // HttpServer (it throws "Invalid status code 0"); surface the browser
      // error as a 502 with a diagnostic header instead.
      final bytes = utf8.encode(result.text);
      request.response.statusCode = HttpStatus.badGateway;
      request.response.headers
        ..set('Content-Type', 'text/plain; charset=utf-8')
        ..set('X-Relay-Error', result.text)
        ..set('Content-Length', bytes.length.toString());
      request.response.add(bytes);
      return;
    }

    if (playlistRequest && !succeeded) {
      _respondBytes(
        request,
        result.bytes,
        result.contentType.isEmpty ? 'text/plain' : result.contentType,
        result,
      );
      return;
    }

    final contentType = result.contentType.toLowerCase();
    final isPlaylist =
        contentType.contains('mpegurl') ||
        contentType.contains('m3u8') ||
        result.text.trimLeft().startsWith('#EXTM3U');

    if (!isPlaylist) {
      final succeeded = result.status >= 200 && result.status < 300;
      // Ranged requests (the preflight segment probe asks for the first
      // 2 KB) return only a prefix of the segment. Such a prefix must
      // never become the cached segment: the next full request would be
      // served the truncated stub (1880 bytes after TS alignment) and
      // Media3 would die with a source error. Only complete, unranged
      // 200 responses may populate or read the cache.
      final hasRange = range != null && range.isNotEmpty;
      final canCache = succeeded && !hasRange && result.status == 200;
      List<int>? bytes = succeeded && !hasRange ? route.cachedBytes : null;
      if (bytes == null) {
        bytes = result.bytes;
        if (succeeded) {
          var decoded = decodeSegment(bytes);
          // TikTok's CDN occasionally truncates a PNG response. A truncated
          // PNG can never be unwrapped, so refetch the full body once instead
          // of handing a PNG to Media3 as video/mp2t.
          if (decoded == null && route.damiTv && _looksLikePng(bytes)) {
            final retry = await fetchHop(upstream, headers);
            if (retry.status >= 200 && retry.status < 300) {
              result = retry;
              bytes = retry.bytes;
              decoded = decodeSegment(bytes);
            }
          }
          if (decoded != null) bytes = decoded;
          lastSegment = decoded == null
              ? 'segment passthrough (${result.contentType}), '
                    '${result.bytes.length} bytes'
              : 'segment unwrapped ${result.bytes.length} -> ${bytes.length} bytes';
          if (canCache) {
            _storeSegmentBytes(route, Uint8List.fromList(bytes));
          }
        } else {
          // Never memoize an error page as a segment — that turns a transient
          // 403 into a permanently broken route.
          lastSegment = 'upstream error HTTP ${result.status}, body not cached';
        }
      } else {
        lastSegment = 'segment served from cache (${bytes.length} bytes)';
      }
      if (myLoader != null && !myLoader.isCompleted) {
        myLoader.complete(result.text);
      }
      _respondBytes(request, bytes, 'video/mp2t', result);
      return;
    }

    final rewritten = await _rewritePlaylist(
      result.text,
      result.finalUrl.isEmpty ? upstream : result.finalUrl,
      route,
      headers,
    );
    if (myLoader != null) {
      _manifestCache['$upstream|${route.damiTv}'] = _CachedManifest(
        rewritten,
        DateTime.now(),
      );
      if (!myLoader.isCompleted) myLoader.complete(rewritten);
    }
    _respondBytes(
      request,
      utf8.encode(rewritten),
      'application/vnd.apple.mpegurl',
      result,
      force200: true,
    );
  }

  Future<String> _rewritePlaylist(
    String playlist,
    String baseUrl,
    _RelayRoute route,
    Map<String, String> headers,
  ) async {
    final base = Uri.tryParse(baseUrl);
    final baseQuery = base?.query ?? '';
    final master = playlist.contains('#EXT-X-STREAM-INF');
    final buffer = StringBuffer();
    var durationSeconds = 2.0;
    var bandwidth = 6000000;
    for (final line in playlist.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) {
        // PDT is optional metadata. Media3 uses it for live-window maths, and
        // a skewed device clock (common in emulators) can push its position
        // outside the buffer after a few playlist refreshes → "Source error".
        if (trimmed.startsWith('#EXT-X-PROGRAM-DATE-TIME:')) continue;
        if (trimmed.startsWith('#EXTINF:')) {
          durationSeconds =
              double.tryParse(
                RegExp(r'#EXTINF:\s*([\d.]+)').firstMatch(trimmed)?.group(1) ??
                    '',
              ) ??
              2.0;
        }
        if (trimmed.startsWith('#EXT-X-STREAM-INF')) {
          bandwidth =
              int.tryParse(
                RegExp(r'BANDWIDTH=(\d+)').firstMatch(trimmed)?.group(1) ?? '',
              ) ??
              6000000;
        }
        if (trimmed.startsWith('#EXT-X-VERSION:')) {
          final version =
              int.tryParse(
                trimmed.replaceFirst('#EXT-X-VERSION:', '').trim(),
              ) ??
              3;
          if (version < 4) {
            buffer.writeln('#EXT-X-VERSION:4');
            continue;
          }
        }
        if (trimmed.startsWith('#EXT-X-KEY') ||
            trimmed.startsWith('#EXT-X-MAP')) {
          final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (uriMatch != null) {
            final resolved =
                base?.resolve(uriMatch.group(1)!).toString() ??
                uriMatch.group(1)!;
            final local = _register(
              resolved,
              route,
              headers,
              trimmed.startsWith('#EXT-X-KEY') ? '.key' : '.ts',
            );
            buffer.writeln(
              line.replaceFirst(uriMatch.group(0)!, 'URI="$local"'),
            );
            continue;
          }
        }
        buffer.writeln(line);
        continue;
      }
      // Variant URLs in a master playlist point to another playlist; segment
      // lines in a media playlist point to media. Both get their own route,
      // so neither is ever mistaken for a .ts file.
      var resolved = base?.resolve(trimmed).toString() ?? trimmed;
      // Signed manifests often carry the token in the query only. Segments on
      // the same host inherit it, exactly like SkyStream's local proxy does.
      if (baseQuery.isNotEmpty) {
        final resolvedUri = Uri.tryParse(resolved);
        if (resolvedUri != null &&
            resolvedUri.query.isEmpty &&
            resolvedUri.host == base?.host) {
          resolved = '$resolved${resolved.contains('?') ? '&' : '?'}$baseQuery';
        }
      }
      // TikTok/ByteDance segments are WebP/RIFF-wrapped MPEG-TS with a 42-byte
      // prefix. Their CDNs reject a server-side fetch but accept a ranged GET
      // from the player. Mirror the reference plugin: emit the CDN URL with an
      // EXT-X-BYTERANGE that skips the wrapper instead of proxying it.
      // DamiTV segments must go through this relay: the CDN serves PNG/WEBP
      // wrappers that only the full-body unwrap path can decode. The direct
      // byte-range trick stays for other providers' TikTok-style CDNs.
      if (!master && !route.damiTv && _isCloakedSegment(resolved)) {
        final bytes = await _cloakedSegmentBytes(
          resolved,
          headers,
          durationSeconds,
          bandwidth,
        );
        buffer.writeln('#EXT-X-BYTERANGE:$bytes@42');
        // Demuxers that gate on path extension reject `.js`/`.image` segment
        // names. An ignored `_ext=.ts` param puts `.ts` last.
        buffer.writeln(
          resolved.contains('?') ? '$resolved&_ext=.ts' : '$resolved?_ext=.ts',
        );
        continue;
      }
      // In a master playlist every non-comment line is a nested playlist,
      // whatever it is named. Registering avoids the old bug where variant
      // URLs were treated as .ts segments.
      buffer.writeln(
        _register(resolved, route, headers, master ? '.m3u8' : '.ts'),
      );
    }
    return buffer.toString();
  }

  static bool _isCloakedSegment(String url) {
    final lower = url.toLowerCase();
    return lower.contains('tiktokcdn') ||
        lower.contains('byteoversea') ||
        lower.contains('ibytedtos') ||
        lower.contains('byteimg') ||
        lower.contains('tplv-obj') ||
        lower.contains('.image') ||
        lower.contains('.webp');
  }

  Future<int> _cloakedSegmentBytes(
    String url,
    Map<String, String> headers,
    double duration,
    int bandwidth,
  ) async {
    try {
      final result = await _fetch(url, <String, String>{
        ...headers,
        'Range': 'bytes=42-255',
      }, useBrowser: true).timeout(const Duration(seconds: 4));
      final contentRange = result.contentRange;
      if (contentRange.isNotEmpty && contentRange.contains('/')) {
        final total = int.tryParse(contentRange.split('/').last.trim());
        if (total != null && total > 42) return total - 42;
      }
    } catch (_) {}
    return _estimatedSegmentBytes(duration, bandwidth);
  }

  static int _estimatedSegmentBytes(double duration, int bandwidth) {
    final raw = (duration * bandwidth / 8 - 42).round();
    final aligned = raw >= 188 ? (raw ~/ 188) * 188 : 188;
    return aligned < 188 ? 188 : aligned;
  }

  String _register(
    String url,
    _RelayRoute parent,
    Map<String, String> h,
    String extension,
  ) {
    final id = 'r${_nextId++}';
    _routes[id] = _RelayRoute(
      url: url,
      headers: Map<String, String>.from(h)..remove('Range'),
      damiTv: parent.damiTv,
      cookies: parent.cookies,
    );
    return 'http://127.0.0.1:${_server!.port}/$id$extension';
  }

  static bool _isSafeBrowse(String url) =>
      Uri.tryParse(url)?.host.contains('safebrowse.io') ?? false;

  static Future<_Fetched> _fetch(
    String url,
    Map<String, String> headers, {
    bool useBrowser = false,
    String credentials = 'include',
    String? userAgent,
  }) async {
    if (useBrowser) {
      // Chromium presents a Chrome TLS fingerprint and manages cookies, which
      // is what these CDNs expect. Dart's HttpClient is rejected by them.
      final browser = await WebViewEmbedProbe.instance.httpFetch(
        url,
        headers: headers,
        credentials: credentials,
        userAgent: userAgent,
      );
      if (browser != null && browser['body'] is String) {
        final bytes = base64.decode(browser['body']! as String);
        final text = utf8.decode(bytes, allowMalformed: true);
        final finalUrl = browser['finalUrl']?.toString() ?? url;
        if (_isSafeBrowse(finalUrl)) {
          return _Fetched(
            status: 0,
            bytes: const <int>[],
            text: 'blocked by safebrowse.io ($finalUrl)',
            contentType: '',
            finalUrl: finalUrl,
            cookies: '',
            contentRange: '',
          );
        }
        return _Fetched(
          status: (browser['status'] as num?)?.toInt() ?? 0,
          bytes: bytes,
          text: text.length > 200000 ? text.substring(0, 200000) : text,
          contentType: browser['contentType']?.toString() ?? '',
          finalUrl: finalUrl,
          cookies: '',
          contentRange: browser['contentRange']?.toString() ?? '',
        );
      }
      // Never silently retry a browser-only hop with Dart: its 403 used to
      // overwrite the real WebView error and hide why the hop failed.
      return _Fetched(
        status: 0,
        bytes: const <int>[],
        text: WebViewEmbedProbe.instance.lastError ?? 'webview fetch failed',
        contentType: '',
        finalUrl: url,
        cookies: '',
        contentRange: '',
      );
    }
    var current = Uri.parse(url);
    final outgoing = <String, String>{...headers};
    final cookies = <String, String>{};

    for (var hop = 0; hop < 6; hop++) {
      if (_isSafeBrowse(current.toString())) {
        return _Fetched(
          status: 0,
          bytes: const <int>[],
          text: 'blocked by safebrowse.io ($current)',
          contentType: '',
          finalUrl: current.toString(),
          cookies: '',
          contentRange: '',
        );
      }
      late final HttpClientResponse response;
      try {
        // getUrl can itself throw the handshake error on some hosts, so it
        // must live inside the same try as close() for the HTTP downgrade.
        final request = await HttpClient().getUrl(current);
        request.followRedirects = false;
        outgoing.forEach((key, value) => request.headers.set(key, value));
        response = await request.close().timeout(const Duration(seconds: 12));
      } on HandshakeException catch (_) {
        // Some CDN edges answer plain HTTP on :443. Retry once over HTTP
        // before surfacing the TLS error to the player. Any handshake
        // failure qualifies: Android reports WRONG_VERSION_NUMBER while
        // desktop Dart reports a generic "Connection terminated".
        if (current.scheme == 'https') {
          current = current.replace(scheme: 'http');
          continue;
        }
        rethrow;
      }
      response.headers.forEach((name, values) {
        if (name.toLowerCase() != 'set-cookie') return;
        for (final raw in values) {
          final pair = raw.split(';').first.trim();
          final index = pair.indexOf('=');
          if (index > 0) {
            cookies[pair.substring(0, index).trim()] = pair
                .substring(index + 1)
                .trim();
          }
        }
      });
      final status = response.statusCode;
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        await response.drain<void>();
        if (location != null && location.isNotEmpty) {
          final next = current.resolve(location);
          // A cross-origin hop must not inherit the site's Referer/Origin,
          // cookies or custom headers. The reference relay strips them so the
          // CDN does not reject the request as a forged same-site fetch.
          if (next.origin != current.origin) {
            outgoing.removeWhere((key, _) {
              final lower = key.toLowerCase();
              return lower == 'referer' ||
                  lower == 'origin' ||
                  lower == 'cookie' ||
                  lower == 'authorization' ||
                  lower.startsWith('x-');
            });
            cookies.clear();
          }
          current = next;
          continue;
        }
      }
      final bytes = await response.fold<List<int>>(
        <int>[],
        (previous, element) => previous..addAll(element),
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      return _Fetched(
        status: status,
        bytes: bytes,
        text: text.length > 200000 ? text.substring(0, 200000) : text,
        contentType: response.headers.value('content-type') ?? '',
        finalUrl: current.toString(),
        cookies: cookies.entries
            .map((entry) => '${entry.key}=${entry.value}')
            .join('; '),
        contentRange: response.headers.value('content-range') ?? '',
      );
    }
    throw const HttpException('too many redirects');
  }

  static void _respondBytes(
    HttpRequest request,
    List<int> bytes,
    String contentType,
    _Fetched result, {
    bool force200 = false,
  }) {
    final response = request.response;
    final range = request.headers.value('range');
    // OkHttp (inside Media3) rejects a 206 that has no Content-Range/Content-
    // Length, and rejects chunked partial responses outright. When WebView
    // ignored our Range we have a complete body, so expose it as a clean 200;
    // keep 206 only when the upstream actually returned a matching range.
    final partial =
        !force200 &&
        range != null &&
        range.isNotEmpty &&
        result.status == 206 &&
        result.contentRange.contains('/');
    response.statusCode = partial
        ? 206
        : (force200 || (result.status == 206) ? 200 : result.status);
    response.headers
      ..set('Content-Type', contentType)
      ..set('Cache-Control', 'no-store')
      ..set('Content-Length', bytes.length.toString())
      ..set('Accept-Ranges', 'bytes');
    if (partial) response.headers.set('Content-Range', result.contentRange);
    response.add(bytes);
  }

  static String _mergeCookies(String existing, String incoming) {
    if (incoming.isEmpty) return existing;
    final merged = <String, String>{};
    for (final part in existing.split(';')) {
      final index = part.indexOf('=');
      if (index > 0) {
        merged[part.substring(0, index).trim()] = part
            .substring(index + 1)
            .trim();
      }
    }
    for (final part in incoming.split(';')) {
      final index = part.indexOf('=');
      if (index > 0) {
        merged[part.substring(0, index).trim()] = part
            .substring(index + 1)
            .trim();
      }
    }
    return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<String?> token({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // The reference plugin measures a single hls-token authorising every /c/
    // channel for ~12h. Re-mint only inside its final 300s, and rate-limit
    // forced re-mints so a 403 on one segment cannot hammer the mint endpoint.
    if (!force && _tk != null && _expires - now > 300) return _tk;
    if (force) {
      final last = _lastForceMint;
      if (last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 1)) {
        return _tk;
      }
      _lastForceMint = DateTime.now();
    }

    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': '$_site/',
      'Origin': _site,
      'Accept': 'application/json',
    };
    // The token is bound to the TLS fingerprint that minted it. messi's
    // playlist gate accepts the plain runtime client, so mint with Dart too;
    // a browser-TLS token gets nginx 403 on /c/*.m3u8.
    final body = await _tokenViaDart(headers);
    if (body == null) return _tk;
    try {
      final data = jsonDecode(body);
      final tk = data is Map ? data['tk']?.toString() : null;
      final exp = data is Map
          ? int.tryParse(data['e']?.toString() ?? '')
          : null;
      if (tk != null && exp != null) {
        _tk = tk;
        _expires = exp;
      }
    } catch (_) {}
    return _tk;
  }

  Future<String?> _tokenViaDart(Map<String, String> headers) async {
    try {
      final request = await HttpClient().getUrl(Uri.parse(_tokenUrl));
      headers.forEach((key, value) => request.headers.set(key, value));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) return null;
      return await utf8.decoder.bind(response).join();
    } catch (_) {
      return null;
    }
  }

  DamiChannelToken? _channelToken;
  DateTime? _channelTokenAt;

  /// The player authorises `/c/` channels with `ct` from `/papi/ch-token`
  /// (the hls-token endpoint covers the separate /dl/ and /live-hls/ feeds).
  /// The token is not TLS-bound: minting it with Dart and fetching the
  /// playlist through the WebView works.
  Future<DamiChannelToken?> channelToken({bool force = false}) async {
    final cached = _channelToken;
    if (!force &&
        cached != null &&
        cached.expiry - nowSeconds > 300 &&
        _channelTokenAt != null &&
        DateTime.now().difference(_channelTokenAt!) <
            const Duration(minutes: 5)) {
      return cached;
    }
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': '$_site/player/hls/',
      'Origin': _site,
      'Accept': 'application/json',
    };
    try {
      final request = await HttpClient().getUrl(
        Uri.parse('$_site/papi/ch-token'),
      );
      headers.forEach((key, value) => request.headers.set(key, value));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok) return cached;
      final body = await utf8.decoder.bind(response).join();
      final parsed = parseChannelTokenJson(body);
      if (parsed != null) {
        _channelToken = parsed;
        _channelTokenAt = DateTime.now();
        return parsed;
      }
    } catch (_) {}
    return cached;
  }

  /// Parses `{"tk":"...","e":123}` from the ch-token endpoint.
  static DamiChannelToken? parseChannelTokenJson(String body) {
    try {
      final data = jsonDecode(body);
      if (data is! Map) return null;
      final tk = data['tk']?.toString();
      final expiry = int.tryParse(data['e']?.toString() ?? '');
      if (tk == null || tk.isEmpty || expiry == null || expiry <= nowSeconds) {
        return null;
      }
      return DamiChannelToken(tk, expiry);
    } catch (_) {
      return null;
    }
  }

  /// Fetch a non-channel messi.damitv.st URL (/dl/, /live-hls/) with the
  /// plain runtime client that minted its hls-token.
  Future<_Fetched?> _fetchMessiWithDartToken(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      var target = url;
      if (!target.contains('tk=')) {
        final tk = await token();
        if (tk == null) return null;
        target = _withToken(_stripToken(target), tk, _expires);
      }
      return await _fetch(target, headers);
    } catch (_) {}
    return null;
  }

  static String _withChannelToken(String url, String ct, int expiry) {
    final uri = Uri.parse(url);
    final params = <String, String>{
      ...uri.queryParameters,
      'ct': ct,
      'e': '$expiry',
    };
    return uri.replace(queryParameters: params).toString();
  }

  static String _withToken(String url, String tk, int expiry) {
    final uri = Uri.parse(url);
    final params = <String, String>{
      ...uri.queryParameters,
      'tk': tk,
      'e': '$expiry',
    };
    return uri.replace(queryParameters: params).toString();
  }

  static String _stripToken(String url) {
    final uri = Uri.parse(url);
    final params = <String, String>{
      for (final entry in uri.queryParameters.entries)
        if (entry.key != 'tk' && entry.key != 'ct' && entry.key != 'e')
          entry.key: entry.value,
    };
    return uri.replace(queryParameters: params).toString();
  }

  /// Rewrites a legacy /c/ channel URL on the site/ping host back to the
  /// media CDN. `ondemand.st/c/...` answers nginx 403; the same token on
  /// `messi.damitv.st/c/...` is the one verified to return a playlist.
  static String? alternateDamiChannelUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.path.startsWith('/c/')) return null;
    if (uri.host != 'ondemand.st' && uri.host != '90minutes.pro') return null;
    return uri.replace(scheme: 'https', host: 'messi.damitv.st').toString();
  }

  /// Segments arrive as raw TS, PNG-wrapped TS, WebP/JPEG-wrapped TS, or
  /// `.js`-named TS. Recover the original MPEG-TS in every case.
  static bool _looksLikePng(List<int> bytes) =>
      bytes.length > 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47;

  static List<int>? decodeSegment(List<int> bytes) {
    final decoded = _decodeSegmentRaw(bytes);
    if (decoded == null || decoded.length < 188 || decoded[0] != 0x47) {
      return decoded;
    }
    // MPEG-TS is strictly 188-byte packets. Decompressed smuggled payloads
    // often carry a few trailing bytes; a partial final packet makes Media3's
    // demuxer fail partway through a run. The reference floors to whole
    // packets too.
    final aligned = (decoded.length ~/ 188) * 188;
    return aligned == decoded.length ? decoded : decoded.sublist(0, aligned);
  }

  static List<int>? _decodeSegmentRaw(List<int> bytes) {
    if (bytes.length > 377 && bytes[0] == 0x47 && bytes[188] == 0x47) {
      return bytes;
    }
    if (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      final pixels = _decodePng(bytes);
      if (pixels != null) {
        // TIKTIKPX frames hide a gzip-like wrapper whose deflate stream is not
        // standard gzip (it is a stored block followed directly by TS). The
        // reliable marker is the TS sync pattern a few bytes after the header.
        final marked = _trimTransportStream(
          _transportAfterMarker(pixels, 'TIKTIKPX', 12),
        );
        if (marked != null) return marked;
        final gzipped = _trimTransportStream(_findGzipPayload(pixels));
        if (gzipped != null) return gzipped;
        final embedded = _trimTransportStream(_findTransportStream(pixels));
        if (embedded != null) return embedded;
      }
    }
    // Marker-based wrappers used by the CDN (see CNC Verse SegmentUnwrap).
    final rawMarker = _indexOfAscii(bytes, 'TIKTIKRAW');
    if (rawMarker >= 0 && rawMarker + 9 < bytes.length) {
      final tail = bytes.sublist(rawMarker + 9);
      if (tail.isNotEmpty && tail[0] == 0x47) return tail;
    }
    final gzipMarker = _indexOfAscii(bytes, 'TIKTIKTSGZ');
    if (gzipMarker >= 0 && gzipMarker + 10 < bytes.length) {
      try {
        final decoded = gzip.decode(bytes.sublist(gzipMarker + 10));
        if (decoded.isNotEmpty && decoded[0] == 0x47) return decoded;
      } catch (_) {}
    }
    final pxMarker = _indexOfAscii(bytes, 'TIKTIKPX');
    if (pxMarker >= 0 && pxMarker + 12 < bytes.length) {
      try {
        final decoded = gzip.decode(bytes.sublist(pxMarker + 12));
        if (decoded.isNotEmpty && decoded[0] == 0x47) return decoded;
      } catch (_) {}
    }
    // PNG with MPEG-TS appended after IEND.
    final iend = _indexOfAscii(bytes, 'IEND');
    if (iend >= 0 && iend + 8 < bytes.length) {
      final tail = bytes.sublist(iend + 8);
      if (tail.length > 188 && tail[0] == 0x47) return tail;
    }
    // messi.damitv.st smuggles TS inside a RIFF/WEBP container.
    final webp = _decodeWebp(bytes);
    if (webp != null) return webp;
    return _findTransportStream(bytes);
  }

  static int _readUint32Le(List<int> bytes, int offset) =>
      bytes[offset] |
      (bytes[offset + 1] << 8) |
      (bytes[offset + 2] << 16) |
      (bytes[offset + 3] << 24);

  static List<int>? _decodeWebp(List<int> bytes) {
    if (bytes.length < 20 ||
        String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WEBP') {
      return null;
    }
    // Raw TS appended after the RIFF container.
    final declaredEnd = 8 + _readUint32Le(bytes, 4);
    if (declaredEnd > 0 &&
        declaredEnd < bytes.length &&
        bytes[declaredEnd] == 0x47) {
      final length = ((bytes.length - declaredEnd) ~/ 188) * 188;
      if (length > 0) return bytes.sublist(declaredEnd, declaredEnd + length);
    }
    // Or TS hidden in an EXIF chunk.
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final tag = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final size = _readUint32Le(bytes, offset + 4);
      final data = offset + 8;
      if ((tag == 'EXIF' || tag == 'exif') &&
          size > 0 &&
          data + size <= bytes.length) {
        final length = (size ~/ 188) * 188;
        if (length > 0) return bytes.sublist(data, data + length);
      }
      final next = data + size + (size & 1);
      if (next <= offset || next > bytes.length) return null;
      offset = next;
    }
    return null;
  }

  static int _indexOfAscii(List<int> bytes, String marker) {
    final pattern = utf8.encode(marker);
    for (var i = 0; i + pattern.length <= bytes.length && i < 262144; i++) {
      var match = true;
      for (var j = 0; j < pattern.length; j++) {
        if (bytes[i + j] != pattern[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  static List<int>? _findGzipPayload(List<int> bytes) {
    for (var i = 0; i + 3 < bytes.length && i < 262144; i++) {
      if (bytes[i] == 0x1f && bytes[i + 1] == 0x8b && bytes[i + 2] == 0x08) {
        try {
          final decoded = gzip.decode(bytes.sublist(i));
          if (decoded.length > 376 && decoded[0] == 0x47) return decoded;
        } catch (_) {}
      }
    }
    return null;
  }

  /// Some wrappers place the TS payload ~98 KB into the decoded image. The
  /// old 64 KB scan window silently missed those segments and served the
  /// PNG wrapper as video/mp2t.
  static List<int>? _findTransportStream(List<int> bytes) {
    final limit = bytes.length - 376;
    if (limit <= 0) return null;
    for (var i = 0; i < limit && i < 262144; i++) {
      if (bytes[i] == 0x47 &&
          bytes[i + 188] == 0x47 &&
          bytes[i + 376] == 0x47) {
        return bytes.sublist(i);
      }
    }
    return null;
  }

  /// The gzip-like wrapper decompresses to a valid TS run followed by a large
  /// tail of padding bytes. Serving that tail as packets makes Media3 report
  /// "Source error" even though the first packets are valid.
  static List<int>? _trimTransportStream(List<int>? bytes) {
    if (bytes == null) return null;
    final limit = bytes.length - 376;
    if (limit <= 0) return null;
    var start = -1;
    for (var i = 0; i < limit && i < 8192; i++) {
      if (bytes[i] == 0x47 &&
          bytes[i + 188] == 0x47 &&
          bytes[i + 376] == 0x47) {
        start = i;
        break;
      }
    }
    if (start < 0) return null;
    var packets = 0;
    while (start + (packets + 1) * 188 <= bytes.length &&
        bytes[start + packets * 188] == 0x47) {
      packets++;
    }
    if (packets < 3) return null;
    return bytes.sublist(start, start + packets * 188);
  }

  static List<int>? _transportAfterMarker(
    List<int> bytes,
    String marker,
    int headerLength,
  ) {
    final start = _indexOfAscii(bytes, marker);
    if (start < 0) return null;
    final from = start + headerLength;
    // The pseudo-gzip header is followed by a 15-byte stored-block preamble
    // before the first TS packet. Search a small window rather than assuming
    // an exact offset, since the wrapper padding varies between CDNs.
    for (
      var offset = from;
      offset + 376 < bytes.length && offset < from + 64;
      offset++
    ) {
      if (bytes[offset] == 0x47 &&
          bytes[offset + 188] == 0x47 &&
          bytes[offset + 376] == 0x47) {
        return bytes.sublist(offset);
      }
    }
    return null;
  }

  /// Decodes an 8-bit non-interlaced PNG into raw scanline bytes so the
  /// embedded gzip/TS payload can be located.
  static List<int>? _decodePng(List<int> bytes) {
    var offset = 8;
    int? width;
    int? height;
    var bitDepth = 8;
    var colorType = 2;
    final idat = BytesBuilder();
    while (offset + 8 <= bytes.length) {
      final length =
          (bytes[offset] << 24) |
          (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          (bytes[offset + 3]);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      final start = offset + 8;
      if (length < 0 || start + length > bytes.length) return null;
      if (type == 'IHDR') {
        width =
            (bytes[start] << 24) |
            (bytes[start + 1] << 16) |
            (bytes[start + 2] << 8) |
            (bytes[start + 3]);
        height =
            (bytes[start + 4] << 24) |
            (bytes[start + 5] << 16) |
            (bytes[start + 6] << 8) |
            (bytes[start + 7]);
        bitDepth = bytes[start + 8];
        colorType = bytes[start + 9];
      } else if (type == 'IDAT') {
        idat.add(bytes.sublist(start, start + length));
      } else if (type == 'IEND') {
        break;
      }
      offset = start + length + 4;
    }
    final channels = switch (colorType) {
      0 => 1,
      2 => 3,
      4 => 2,
      6 => 4,
      _ => 0,
    };
    if (width == null || height == null || bitDepth != 8 || channels == 0) {
      return null;
    }
    final stride = width * channels;
    final decoded = zlib.decode(idat.takeBytes());
    if (decoded.length < (stride + 1) * height) return null;

    final result = <int>[];
    var cursor = 0;
    var previous = List<int>.filled(stride, 0);
    for (var y = 0; y < height; y++) {
      final filter = decoded[cursor++];
      final row = decoded.sublist(cursor, cursor + stride);
      cursor += stride;
      final current = List<int>.filled(stride, 0);
      for (var x = 0; x < stride; x++) {
        final left = x >= channels ? current[x - channels] : 0;
        final up = previous[x];
        final upperLeft = x >= channels ? previous[x - channels] : 0;
        late final int value;
        if (filter == 0) {
          value = row[x];
        } else if (filter == 1) {
          value = row[x] + left;
        } else if (filter == 2) {
          value = row[x] + up;
        } else if (filter == 3) {
          value = row[x] + ((left + up) >> 1);
        } else if (filter == 4) {
          value = row[x] + _paeth(left, up, upperLeft);
        } else {
          return null;
        }
        current[x] = value & 0xff;
      }
      result.addAll(current);
      previous = current;
    }
    return result;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    return pb <= pc ? b : c;
  }
}

final class _RelayRoute {
  _RelayRoute({
    required this.url,
    required this.headers,
    required this.damiTv,
    this.cookies = '',
    DateTime? created,
  }) : created = created ?? DateTime.now();

  final String url;
  final Map<String, String> headers;
  final bool damiTv;
  String cookies;
  final DateTime created;

  /// Decoded segment bytes, reused when a live playlist overlaps segments
  /// across refreshes and the player asks for the same URL again.
  Uint8List? cachedBytes;
}

final class _CachedManifest {
  const _CachedManifest(this.body, this.at);

  final String body;
  final DateTime at;
}

final class _NegativeEntry {
  const _NegativeEntry(this.status, this.body, this.at);

  final int status;
  final String body;
  final DateTime at;
}

final class _Fetched {
  const _Fetched({
    required this.status,
    required this.bytes,
    required this.text,
    required this.contentType,
    required this.finalUrl,
    required this.cookies,
    required this.contentRange,
  });

  final int status;
  final List<int> bytes;
  final String text;
  final String contentType;
  final String finalUrl;
  final String cookies;
  final String contentRange;
}

/// The per-channel authorisation minted by the DamiTV/OnDemand player page.
final class DamiChannelToken {
  const DamiChannelToken(this.token, this.expiry);

  final String token;
  final int expiry;
}
