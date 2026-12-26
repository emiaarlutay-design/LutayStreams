import 'dart:async';

import '../../data/models/stream_source.dart';
import '../utils/stream_header_parser.dart';
import 'api_client.dart';

/// Outcome of checking a playlist before handing it to ExoPlayer.
///
/// ExoPlayer reports almost every HTTP failure as a generic
/// `ExoPlaybackException: Source error`. Probing here gives us the real status
/// code, content type and body snippet, lets us repair a stale Referer from the
/// final redirect URL, and lets us pick a variant that actually responds.
class StreamPreflightResult {
  const StreamPreflightResult({
    required this.ok,
    required this.url,
    required this.headers,
    required this.detail,
  });

  final bool ok;
  final String url;
  final Map<String, String> headers;
  final String detail;
}

class StreamPreflight {
  const StreamPreflight(this._api);

  final ApiClient _api;

  static const Duration _perAttempt = Duration(seconds: 6);
  static const Duration _mediaProbe = Duration(seconds: 4);

  Future<StreamPreflightResult> inspect(StreamSource source) async {
    final url = source.url.trim();
    final notes = <String>[];

    // Probing a non-playlist URL would download the whole file. Only playlists
    // are checked; mp4/flv sources go straight to the player.
    if (!_isPlaylist(url)) {
      return StreamPreflightResult(
        ok: true,
        url: url,
        headers: source.headers,
        detail: 'Skipped (not an HLS playlist).',
      );
    }

    final candidates = <Map<String, String>>[
      if (source.headers.isNotEmpty) Map<String, String>.from(source.headers),
      // The Sportify family serves manifests from chatgpt.hereisman.net but
      // segments from unrelated hosts that require the manifest site's own
      // Referer, not the gooz.aapmains.net one used for the page fetch.
      if (url.contains('chatgpt.hereisman.net') ||
          url.contains('habiteici1.ir')) ...<Map<String, String>>[
        <String, String>{
          'User-Agent': StreamHeaderParser.browserUa,
          'Referer': 'https://chatgpt.hereisman.net/',
          'Origin': 'https://chatgpt.hereisman.net',
        },
      ],
      <String, String>{'User-Agent': StreamHeaderParser.browserUa},
      const <String, String>{},
    ];
    final seen = <String>{};
    var servingUrl = url;

    for (final original in candidates) {
      if (!seen.add(original.toString())) continue;
      var headers = Map<String, String>.from(original);
      UrlProbe probe;
      var started = DateTime.now();
      Future<UrlProbe> probeOnce() =>
          _api.probeUrl(servingUrl, headers: headers).timeout(_perAttempt);
      try {
        probe = await probeOnce();
      } on TimeoutException {
        // Slow first byte on mobile networks is common, and this candidate
        // may be the only header set the CDN accepts — retry it once
        // instead of falling through to header sets that only earn 403s.
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        notes.add(
          '${_label(headers)}: timed out after ${elapsed}ms; retrying once',
        );
        started = DateTime.now();
        try {
          probe = await probeOnce();
        } catch (error) {
          final retryElapsed = DateTime.now()
              .difference(started)
              .inMilliseconds;
          notes.add(
            '${_label(headers)}: transport error after ${retryElapsed}ms '
            '(${error.runtimeType}): $error; request=$servingUrl',
          );
          continue;
        }
      } catch (error) {
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        notes.add(
          '${_label(headers)}: transport error after ${elapsed}ms '
          '(${error.runtimeType}): $error; request=$servingUrl',
        );
        continue;
      }
      notes.add(_probeDescription(_label(headers), probe, started));

      // A 403 from a CDN edge is usually a stale Referer/Origin. The reference
      // plugin repairs it by setting both to the final response URL's origin.
      if (probe.status == 401 || probe.status == 403) {
        final finalUri = Uri.tryParse(probe.finalUrl);
        if (finalUri != null) {
          // The reference plugin keeps a host → terminal-Referer registry;
          // the generic final-origin fallback is only the last resort.
          for (final referer in <String>{
            _registryReferer(finalUri.host),
            '${finalUri.origin}/',
          }) {
            if (referer.isEmpty) continue;
            final repaired = <String, String>{
              ...headers,
              'Referer': referer,
              'Origin': Uri.tryParse(referer)?.origin ?? finalUri.origin,
            };
            if (!seen.add('repair:$referer')) continue;
            final repairStarted = DateTime.now();
            try {
              final retry = await _api
                  .probeUrl(servingUrl, headers: repaired)
                  .timeout(_perAttempt);
              notes.add(
                _probeDescription(
                  'referer repair $referer',
                  retry,
                  repairStarted,
                ),
              );
              if (_usable(retry)) {
                probe = retry;
                headers = repaired;
                break;
              }
            } catch (error) {
              final elapsed = DateTime.now()
                  .difference(repairStarted)
                  .inMilliseconds;
              notes.add(
                'referer repair $referer failed after ${elapsed}ms '
                '(${error.runtimeType}): $error',
              );
            }
          }
        }
      }

      // SportsBite warms a channel on first request and answers 503 with a
      // `retry_after` hint. One short retry is enough in practice.
      if (probe.status == 503 && probe.body.toLowerCase().contains('warming')) {
        final warmStarted = DateTime.now();
        try {
          await Future<void>.delayed(const Duration(seconds: 1));
          final retry = await _api
              .probeUrl(servingUrl, headers: headers)
              .timeout(_perAttempt);
          notes.add(_probeDescription('warm retry', retry, warmStarted));
          if (_usable(retry)) probe = retry;
        } catch (error) {
          notes.add('warm retry failed: $error');
        }
      }

      if (!_usable(probe)) continue;

      // ExoPlayer resolves relative segment URLs against the URL it opens, not
      // the final URL after redirects. Start it at the final URL so relative
      // segments and AES keys resolve correctly.
      final playlistUrl = probe.finalUrl.isNotEmpty
          ? probe.finalUrl
          : servingUrl;
      servingUrl = playlistUrl;
      if (probe.cookies.isNotEmpty) {
        headers['Cookie'] = probe.cookies;
        notes.add('session cookies: ${probe.cookies.length} chars');
      }

      final body = probe.body.trimLeft();
      if (body.startsWith('#EXTM3U')) {
        final serving = await _pickVariant(body, playlistUrl, headers, notes);
        final mediaUrl = serving?.url ?? playlistUrl;
        final mediaBody = serving?.body ?? body;
        if (serving != null) {
          // Some CDNs (OK.ru/vkuser) serve the picked variant from an
          // extensionless path (/video/). Media3 mis-sniffs those and
          // fails instantly even when every hop 200s, so keep the master
          // URL (whose path ends in .m3u8) in that case — the variant body
          // above still verified the segments.
          final servingPath = Uri.tryParse(serving.url)?.path ?? serving.url;
          if (servingPath.contains('.m3u8')) servingUrl = serving.url;
        }
        // A playlist that opens but whose segments return 403 is the most
        // common cause of ExoPlayer's generic "Source error". Only accept a
        // header set that works for the media too.
        if (!await _verifyMedia(mediaBody, mediaUrl, headers, notes)) {
          continue;
        }
      } else if (body.startsWith('<') || body.startsWith('{')) {
        // A 200 that returns an HTML/JSON page is not media — keep looking.
        notes.add('response is HTML/JSON, not media');
        continue;
      }

      return StreamPreflightResult(
        ok: true,
        url: servingUrl,
        headers: headers,
        detail: notes.join('\n'),
      );
    }

    return StreamPreflightResult(
      ok: false,
      url: servingUrl,
      headers: source.headers,
      detail: notes.join('\n'),
    );
  }

  Future<({String url, String body})?> _pickVariant(
    String master,
    String finalUrl,
    Map<String, String> headers,
    List<String> notes,
  ) async {
    final variants = variantUrls(master, finalUrl);
    if (variants.isEmpty) return null;
    // Highest bitrate first, but only probe a couple so opening a stream stays
    // fast. Falling back to the master keeps ABR when every probe fails.
    for (final variant in variants.take(2)) {
      final started = DateTime.now();
      try {
        final probe = await _api
            .probeUrl(variant, headers: headers)
            .timeout(_perAttempt);
        notes.add(
          _probeDescription(
            'variant ${variant.split('/').last}',
            probe,
            started,
          ),
        );
        if (_usable(probe) && probe.body.trimLeft().startsWith('#EXTM3U')) {
          if (probe.cookies.isNotEmpty) {
            headers['Cookie'] = probe.cookies;
          }
          return (url: probe.finalUrl, body: probe.body.trimLeft());
        }
      } catch (error) {
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        notes.add(
          'variant probe failed after ${elapsed}ms '
          '(${error.runtimeType}): $error; request=$variant',
        );
      }
    }
    return null;
  }

  /// Returns variant URLs sorted by declared bandwidth (highest first).
  static List<String> variantUrls(String master, String finalUrl) {
    final base = Uri.tryParse(finalUrl);
    final rows = <(int bandwidth, String url)>[];
    final lines = master.split('\n');
    for (var i = 0; i < lines.length - 1; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final bandwidth =
          int.tryParse(
            RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
          ) ??
          0;
      final target = lines[i + 1].trim();
      if (target.isEmpty || target.startsWith('#')) continue;
      final resolved = base?.resolve(target).toString() ?? target;
      if (resolved.startsWith('http')) rows.add((bandwidth, resolved));
    }
    rows.sort((a, b) => b.$1.compareTo(a.$1));
    return rows.map((row) => row.$2).toList();
  }

  /// Fetches the first key/segment with the same headers ExoPlayer will use.
  /// A playlist that returns 200 while its segments return 403 is the classic
  /// signature of a missing cookie or wrong Referer.
  Future<bool> _verifyMedia(
    String playlist,
    String playlistUrl,
    Map<String, String> headers,
    List<String> notes,
  ) async {
    final base = Uri.tryParse(playlistUrl);
    final key = _firstKeyUri(playlist, base);
    final segment = _firstSegmentUri(playlist, base);
    if (key == null && segment == null) return true;

    if (key != null) {
      final started = DateTime.now();
      try {
        final probe = await _api
            .probeUrl(key, headers: headers)
            .timeout(_perAttempt);
        notes.add(_probeDescription('AES key', probe, started));
        if (!_usable(probe)) return false;
      } on TimeoutException catch (_) {
        // A slow CDN does not prove the segment is broken — let ExoPlayer try.
        notes.add('AES key probe timed out (inconclusive)');
      } catch (error) {
        notes.add('AES key probe failed: $error');
        return false;
      }
    }
    if (segment == null) return true;
    final started = DateTime.now();
    try {
      final probe = await _api
          .probeUrl(
            segment,
            headers: <String, String>{...headers, 'Range': 'bytes=0-2047'},
          )
          .timeout(_mediaProbe);
      notes.add(_probeDescription('first segment', probe, started));
      // A 200/206 that returns an image or an HTML page is not media. Handing
      // it to ExoPlayer only produces a generic "Source error".
      final contentType = probe.contentType.toLowerCase();
      if (contentType.contains('image/') ||
          contentType.contains('text/html') ||
          contentType.contains('json')) {
        notes.add('segment is not media ($contentType)');
        return false;
      }
      return probe.status == 200 || probe.status == 206 || probe.status == 416;
    } on TimeoutException catch (_) {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      notes.add(
        'first segment probe timed out after ${elapsed}ms (inconclusive)',
      );
      return true;
    } catch (error) {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      notes.add(
        'first segment probe failed after ${elapsed}ms '
        '(${error.runtimeType}): $error; request=$segment',
      );
      return false;
    }
  }

  static String? _firstKeyUri(String playlist, Uri? base) {
    final match = RegExp(
      r'#EXT-X-KEY[^,\n]*URI="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(playlist);
    if (match == null) return null;
    final uri = match.group(1)!;
    return base?.resolve(uri).toString() ?? uri;
  }

  static String? _firstSegmentUri(String playlist, Uri? base) {
    final lines = playlist.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (!lines.sublist(0, i).any((l) => l.trim().startsWith('#EXTINF'))) {
        continue;
      }
      return base?.resolve(line).toString() ?? line;
    }
    return null;
  }

  /// Terminal Referers observed by the reference plugin. These CDNs reject a
  /// Referer set to the media host's own origin.
  static String _registryReferer(String host) {
    final lower = host.toLowerCase();
    if (lower.contains('strmd.st') ||
        lower.contains('streamed') ||
        lower.contains('vivo551')) {
      return 'https://embed.st/';
    }
    if (lower.contains('tiestep') ||
        lower.contains('dlive') ||
        lower.contains('dlstreams') ||
        lower.contains('assetrage')) {
      return 'https://assetrage.net/';
    }
    if (lower.contains('dynproclaim.net')) return 'https://dynproclaim.net/';
    if (lower.contains('hockey.do')) return 'https://play.matchli.st/';
    if (RegExp(r'edgestream\d*\.pro').hasMatch(lower)) {
      return 'https://streame.center/';
    }
    return '';
  }

  static bool _usable(UrlProbe probe) =>
      probe.status >= 200 && probe.status < 300;

  static bool _isPlaylist(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.m3u8') ||
        lower.contains('/playlist') ||
        lower.contains('load-playlist');
  }

  static String _probeDescription(
    String label,
    UrlProbe probe,
    DateTime started,
  ) {
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    final contentType = probe.contentType.isEmpty
        ? 'unknown-content-type'
        : probe.contentType;
    return '$label: HTTP ${probe.status} ($contentType) in ${elapsed}ms; '
        'final=${probe.finalUrl.isEmpty ? '(not reported)' : probe.finalUrl}; '
        'body=${_snippet(probe.body)}';
  }

  static String _label(Map<String, String> headers) {
    final ua = headers['User-Agent'] ?? headers['user-agent'];
    final agent = ua == null
        ? 'no-UA'
        : ua.contains('Dalvik')
        ? 'Dalvik'
        : 'browser-UA';
    final referer = headers['Referer'] ?? headers['referer'];
    final origin = headers['Origin'] ?? headers['origin'];
    return '$agent; referer=${referer ?? '(none)'}; '
        'origin=${origin ?? '(none)'}; header-keys=${headers.keys.join('|')}';
  }

  static String _snippet(String body) {
    final clean = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return '(empty body)';
    return clean.length > 120 ? '${clean.substring(0, 120)}…' : clean;
  }
}
