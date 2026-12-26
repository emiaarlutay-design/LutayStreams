import 'dart:async';

import '../../../core/constants/source_endpoints.dart';
import '../../../core/crypto/sportzx_crypto.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/stream_header_parser.dart';
import '../../../data/models/sport_event.dart';
import '../../../data/models/stream_source.dart';

/// Fetches and decrypts SportzX's per-event channel files from its gateways.
/// Gateway sessions are minted fresh, while the republished DudeTV plaintext
/// catalogue is a snapshot whose session URLs expire within hours (403), so
/// gateways are tried first and the plaintext catalogue is the fallback for
/// when a gateway cipher rotation cannot be decoded.
class SportzXResolver {
  const SportzXResolver(this._api);

  final ApiClient _api;

  Future<List<StreamSource>> resolve(SportEvent event) async {
    if (event.sourceEventId == null) return event.streams;

    List<dynamic>? decoded;
    for (final gateway in SourceEndpoints.sportzXGateways) {
      for (final suffix in <String>[
        '${event.sourceEventId}.json',
        '${event.sourceEventId}e.json',
      ]) {
        try {
          final response = await _api
              .getJson('${gateway}channels/$suffix')
              .timeout(const Duration(seconds: 8));
          final data = response is Map ? response['data']?.toString() : null;
          if (data == null || data.isEmpty) continue;
          final parsed = SportzXCrypto.decode(data);
          if (parsed is List) {
            decoded = parsed;
            break;
          }
        } catch (_) {}
      }
      if (decoded != null) break;
    }
    decoded ??= await _plaintextChannels(event.sourceEventId!);
    if (decoded == null) return event.streams;

    final byName = <String, Map<String, dynamic>>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final title = map['title']?.toString() ?? '';
      if (title.isNotEmpty) byName[_normalize(title)] = map;
    }

    return event.streams
        .map((stream) {
          final channel = byName[_normalize(stream.channelName ?? stream.name)];
          if (channel == null) return stream;
          // The upstream app sends a Dalvik UA and no Referer/Origin unless the
          // link itself carries one. Sending desktop-browser defaults makes some
          // CDN edges reject the playlist.
          final link = StreamHeaderParser.parse(
            channel['link']?.toString() ?? '',
            userAgent: StreamHeaderParser.dalvikUa,
            addContextDefaults: false,
          );
          final url = link.url;
          if (url.isEmpty) return stream;
          if (url.contains('chatgpt.hereisman.net')) {
            link.headers.putIfAbsent(
              'Referer',
              () => 'https://gooz.aapmains.net',
            );
          }
          final lower = url.toLowerCase();
          final type = channel['type']?.toString() ?? '';
          final api = channel['api']?.toString() ?? '';
          // ClearKey DASH (Willow/Fancode in the official app): the `api`
          // field carries the kid:key pair for the manifest's CENC tracks,
          // and the Better Player backend opens a ClearKey session with it.
          // Publish it as DASH instead of dropping the source entirely.
          if (StreamHeaderParser.isDrmType(type) &&
              api.isNotEmpty &&
              lower.contains('.mpd') &&
              !lower.contains('localhost') &&
              !lower.contains('matkeritnagurorxbxb.store') &&
              !lower.contains('ksohls.ru')) {
            return stream.copyWith(
              url: url,
              headers: link.headers,
              kind: StreamKind.dash,
              requiresDrm: true,
              drmLicense: api,
              isEmbed: false,
            );
          }
          // A listing-embedded HLS link is already usable; keep it. (An
          // embedded .mpd mislabelled as HLS falls through so the detail
          // entry can reclassify it instead of playing it without keys.)
          if (stream.url.isNotEmpty &&
              stream.kind == StreamKind.hls &&
              !stream.url.toLowerCase().contains('.mpd')) {
            return stream;
          }
          // Publish only HLS here, and never localhost or addon-proxy URLs
          // that ExoPlayer would mis-sniff.
          if (lower.contains('.mpd') ||
              lower.contains('/dash/') ||
              lower.contains('/api/manifest') ||
              lower.contains('localhost') ||
              lower.contains('matkeritnagurorxbxb.store') ||
              lower.contains('ksohls.ru') ||
              channel['drmType'] != null ||
              type == 'cenc' ||
              !(lower.contains('.m3u8') ||
                  lower.contains('/playlist') ||
                  lower.contains('load-playlist'))) {
            return stream;
          }
          return stream.copyWith(
            url: url,
            headers: link.headers,
            kind: StreamKind.hls,
            isEmbed: StreamHeaderParser.isEmbedType(type),
          );
        })
        .toList(growable: false);
  }

  Future<List<dynamic>?> _plaintextChannels(String eventId) async {
    try {
      final raw = await _api.getJsonList(
        SourceEndpoints.dudeTvChannel(int.tryParse(eventId) ?? 0),
      );
      return raw.isEmpty ? null : raw;
    } catch (_) {
      return null;
    }
  }

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim();
}
