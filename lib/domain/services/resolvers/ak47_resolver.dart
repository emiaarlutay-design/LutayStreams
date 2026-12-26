import '../../../core/constants/source_endpoints.dart';
import '../../../core/crypto/ak47_crypto.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/stream_header_parser.dart';
import '../../../data/models/stream_source.dart';

/// Resolves AK47's encrypted `pro/*.txt` stream manifests.
class Ak47Resolver {
  const Ak47Resolver(this._api);

  final ApiClient _api;

  Future<StreamSource?> resolve(StreamSource embed) async {
    final candidates = await _candidateMaps(embed);
    if (candidates == null || candidates.isEmpty) return null;

    final wanted = embed.channelName?.trim().toLowerCase() ?? '';
    final hashIndex = int.tryParse(
      embed.id.substring(embed.id.lastIndexOf('#') + 1),
    );
    final selected = hashIndex != null && hashIndex < candidates.length
        ? candidates[hashIndex]
        : candidates.firstWhere(
            (item) => item['name']?.toString().trim().toLowerCase() == wanted,
            orElse: () => candidates.first,
          );

    return _buildSource(embed, selected);
  }

  /// Every playable channel in the detail manifest, named after its feed
  /// entry. Used when the listing produced a single placeholder (no
  /// per-name `link_names` rows) so AK47 matches show their full source
  /// list like the other template apps.
  Future<List<StreamSource>> resolveAll(StreamSource embed) async {
    final candidates = await _candidateMaps(embed);
    if (candidates == null) return const <StreamSource>[];
    final built = <StreamSource>[];
    for (var index = 0; index < candidates.length; index++) {
      final source = await _buildSource(embed, candidates[index], index: index);
      if (source != null) built.add(source);
    }
    return built;
  }

  Future<List<Map<String, dynamic>>?> _candidateMaps(StreamSource embed) async {
    final path = embed.url.contains(SourceEndpoints.ak47Base)
        ? Uri.parse(embed.url).path.replaceFirst('/', '')
        : embed.url.replaceFirst(RegExp(r'^https?://[^/]+/'), '');
    if (!path.startsWith('pro/') && !path.endsWith('.txt')) return null;

    final body = await _api.getText(
      '${SourceEndpoints.ak47Base}/$path',
      headers: const <String, String>{'User-Agent': 'okhttp/4.9.2'},
    );
    final decoded = Ak47Crypto.decrypt(body);
    if (decoded is! List) return null;

    final candidates = <Map<String, dynamic>>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      var link = map['link']?.toString() ?? '';
      if (link.isEmpty) continue;
      final lower = link.toLowerCase();
      final isDash = lower.contains('.mpd') || lower.contains('/dash/');
      if (isDash && !_isClearKeyDash(map, lower)) continue;
      if (!isDash &&
          (lower.contains('cenc') ||
              lower.contains('embed.st') ||
              lower.contains('embedindia.st') ||
              lower.contains('strmd.st') ||
              lower.contains('wasm'))) {
        continue;
      }
      candidates.add(map);
    }
    return candidates;
  }

  static bool _isClearKeyDash(Map<String, dynamic> map, String lowerUrl) {
    if (!lowerUrl.contains('.mpd')) return false;
    final api = map['api']?.toString() ?? '';
    if (api.isEmpty) return false;
    final type = map['type']?.toString() ?? '';
    return StreamHeaderParser.isDrmType(type) || api.contains(':');
  }

  Future<StreamSource?> _buildSource(
    StreamSource embed,
    Map<String, dynamic> selected, {
    int? index,
  }) async {
    final lower = selected['link']!.toString().toLowerCase();
    final isClearKeyDash = _isClearKeyDash(selected, lower);
    final api = selected['api']?.toString() ?? '';

    var link = selected['link']!.toString();
    final headers = <String, String>{
      'Referer': 'http://www.fawanews.sc/',
      'Origin': 'http://www.fawanews.sc',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
    };
    final parts = link.split('|');
    link = parts.first.trim();
    if (parts.length > 1) {
      for (final pair in parts.sublist(1).join('|').split('&')) {
        final eq = pair.indexOf('=');
        if (eq < 0) continue;
        final key = pair.substring(0, eq).trim().toLowerCase();
        final value = pair.substring(eq + 1).trim();
        if (key == 'referer' || key == 'http-referrer') {
          headers['Referer'] = value;
        } else if (key == 'origin' || key == 'http-origin') {
          headers['Origin'] = value;
        } else if (key == 'user-agent' || key == 'http-user-agent') {
          headers['User-Agent'] = value;
        }
      }
    }
    if (!link.startsWith('http')) {
      // Some feeds point at a token API instead of a media URL.
      final tokenApi = selected['tokenApi']?.toString() ?? '';
      if (tokenApi.isNotEmpty) {
        try {
          final body = await _api.getText(
            tokenApi,
            headers: <String, String>{
              'User-Agent': StreamHeaderParser.browserUa,
              'Referer': 'https://hellobabu.xyz/',
            },
          );
          final match = RegExp(
            r'(?:playback_url|url|hlsManifestUrl|src)\s*[:=]\s*'
            r'["\x27](https?://[^"\x27]+)["\x27]',
          ).firstMatch(body);
          if (match != null) link = match.group(1)!;
        } catch (_) {}
      }
    }
    if (!link.startsWith('http')) return null;

    final itemName =
        (selected['name']?.toString() ?? selected['title']?.toString() ?? '')
            .trim();
    return embed.copyWith(
      id: index != null ? '${embed.id}#$index' : null,
      name: index != null && itemName.isNotEmpty ? itemName : null,
      channelName: index != null && itemName.isNotEmpty ? itemName : null,
      url: link,
      kind: isClearKeyDash ? StreamKind.dash : StreamKind.hls,
      requiresDrm: isClearKeyDash,
      drmLicense: isClearKeyDash && api.isNotEmpty ? api : null,
      isEmbed: false,
      headers: headers,
    );
  }
}
