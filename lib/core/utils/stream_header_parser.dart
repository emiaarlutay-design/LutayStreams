/// Parses the `URL|header=value&header=value` form used by SportzX, AK47 and
/// several other JSON feeds.
abstract final class StreamHeaderParser {
  static const String browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  /// SportzX links are served to the upstream Android app; a desktop Chrome UA
  /// is rejected by some of their CDN edges.
  static const String dalvikUa =
      'Dalvik/2.1.0 (Linux; U; Android 13; Pixel 7 Pro Build/TQ3A.230901.001)';

  static ({String url, Map<String, String> headers}) parse(
    String raw, {
    String userAgent = browserUa,
    bool addContextDefaults = true,
  }) {
    final parts = raw.split('|');
    final url = parts.first.trim();
    final headers = <String, String>{'User-Agent': userAgent};
    if (parts.length > 1) {
      for (final pair in parts.sublist(1).join('|').split('&')) {
        final index = pair.indexOf('=');
        if (index <= 0) continue;
        final key = pair.substring(0, index).trim().toLowerCase();
        final value = pair.substring(index + 1).trim();
        if (value.isEmpty) continue;
        switch (key) {
          case 'user-agent':
          case 'http-user-agent':
            headers['User-Agent'] = value;
            break;
          case 'referer':
          case 'http-referrer':
          case 'referrer':
            headers['Referer'] = value;
            break;
          case 'origin':
          case 'http-origin':
            headers['Origin'] = value;
            break;
          default:
            headers[pair.substring(0, index).trim()] = value;
        }
      }
    }
    // Most CDN hosts reject a bare User-Agent request. Feed links often omit
    // Referer/Origin entirely — supply the stream's own origin as a default.
    // SportzX is the exception: its reference client sends only the UA unless
    // the link itself carries a Referer.
    final uri = Uri.tryParse(url);
    if (addContextDefaults && uri != null && uri.hasScheme) {
      final origin = uri.origin;
      headers.putIfAbsent('Referer', () => '$origin/');
      headers.putIfAbsent('Origin', () => origin);
    }
    return (url: url, headers: headers);
  }

  /// Feed `type` values: 1 = DASH/ClearKey, 2/5 = embed page, otherwise HLS.
  static bool isDrmType(String type) => type.trim() == '1';

  static bool isEmbedType(String type) {
    final value = type.trim();
    return value == '2' || value == '5';
  }
}
