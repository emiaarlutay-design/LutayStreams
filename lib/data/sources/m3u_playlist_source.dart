import '../../core/network/api_client.dart';
import '../models/iptv_channel.dart';

/// Generic M3U/XSPF-lite playlist reader.
///
/// Handles the attribute style used by iptv-org / Free-TV:
/// `#EXTINF:-1 tvg-name="..." tvg-logo="..." tvg-id="..." group-title="...",Name`
/// plus the Ⓢ (SD), Ⓨ (YouTube), Ⓖ (geo-blocked) quality markers.
class M3uPlaylistSource {
  const M3uPlaylistSource(
    this._api, {
    required this.id,
    required this.name,
    required this.url,
    this.sportsOnly = true,
    this.defaultHeaders = const <String, String>{},
    this.dropDrm = false,
  });

  final ApiClient _api;
  final String id;
  final String name;
  final String url;
  final bool sportsOnly;

  /// Headers applied when a row has no `#EXTVLCOPT` values of its own.
  final Map<String, String> defaultHeaders;

  /// Drop DASH / CENC rows that cannot be played by the HLS player.
  final bool dropDrm;

  Future<List<IptvChannel>> fetch() async {
    final text = await _api.getText(url);
    return parse(text);
  }

  List<IptvChannel> parse(String text) {
    final channels = <IptvChannel>[];
    String? extInf;
    final vlcHeaders = <String, String>{};

    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTVLCOPT:')) {
        _readVlcOption(line.substring(11).trim(), vlcHeaders);
        continue;
      }
      if (line.startsWith('#EXTINF:')) {
        extInf = line.substring(8).trim();
        continue;
      }
      if (line.startsWith('#')) continue;

      if (extInf != null) {
        if (!(dropDrm && _isDrm(line))) {
          final channel = _toChannel(extInf, line, vlcHeaders);
          if (channel != null && (!sportsOnly || channel.isSports)) {
            channels.add(channel);
          }
        }
        extInf = null;
        vlcHeaders.clear();
      }
    }
    return channels;
  }

  static bool _isDrm(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.mpd') ||
        lower.contains('/dash/') ||
        lower.contains('cenc');
  }

  static void _readVlcOption(String option, Map<String, String> headers) {
    final index = option.indexOf('=');
    if (index <= 0) return;
    final key = option.substring(0, index).trim().toLowerCase();
    final value = option.substring(index + 1).trim();
    if (key == 'http-referrer' || key == 'http-referer') {
      headers['Referer'] = value;
    } else if (key == 'http-origin') {
      headers['Origin'] = value;
    } else if (key == 'http-user-agent') {
      headers['User-Agent'] = value;
    }
  }

  IptvChannel? _toChannel(
    String extInf,
    String url,
    Map<String, String> vlcHeaders,
  ) {
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;

    final attributes = <String, String>{};
    for (final match in RegExp(r'([\w-]+)="([^"]*)"').allMatches(extInf)) {
      attributes[match.group(1)!.toLowerCase()] = match.group(2)!;
    }

    final displayName = _displayName(extInf);
    if (displayName.isEmpty) return null;

    final cleanName = displayName
        .replaceAll(RegExp(r'[\u24B6-\u24E9]'), '')
        .trim();
    final group = attributes['group-title'] ?? 'Unsorted';
    final tvgId = attributes['tvg-id'];

    return IptvChannel(
      id: tvgId?.isNotEmpty == true
          ? '$id:$tvgId'
          : '$id:${cleanName.toLowerCase().replaceAll(RegExp(r'\s+'), '-')}',
      name: cleanName,
      url: url,
      group: group,
      logo: attributes['tvg-logo'],
      tvgId: tvgId,
      playlistId: id,
      headers: <String, String>{...defaultHeaders, ...vlcHeaders}
        ..putIfAbsent('Origin', () {
          final referer = vlcHeaders['Referer'] ?? defaultHeaders['Referer'];
          final uri = referer == null ? null : Uri.tryParse(referer);
          return uri == null ? '' : uri.origin;
        })
        ..removeWhere((key, value) => value.isEmpty),
      keywords: [attributes['tvg-name'] ?? '', group],
    );
  }

  static String _displayName(String extInf) {
    var inQuotes = false;
    var comma = -1;
    for (var i = 0; i < extInf.length; i++) {
      final char = extInf[i];
      if (char == '"') {
        inQuotes = !inQuotes;
      } else if (char == ',' && !inQuotes) {
        comma = i;
      }
    }
    return (comma >= 0 ? extInf.substring(comma + 1) : extInf).trim();
  }
}
