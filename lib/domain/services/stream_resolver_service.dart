import '../../core/constants/source_endpoints.dart';
import '../../core/crypto/sportzx_crypto.dart';
import '../../core/network/api_client.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';

class _ResolvedFeed {
  const _ResolvedFeed(this.title, this.url, this.api, this.type, this.headers);

  final String title;
  final String url;
  final String api;
  final String type;
  final Map<String, String> headers;
}

/// Resolves DUDE TV's lazy per-event `channels/{id}.json` feed.
///
/// The JSON uses `type: "1"` for ClearKey-protected DASH (played through a
/// ClearKey session when the entry carries its kid:key `api` pair) and
/// `type: "2"/"5"` for redirect/embed pages.
class DudeTvStreamResolver {
  DudeTvStreamResolver(this._api);

  final ApiClient _api;
  final Map<String, Future<List<_ResolvedFeed>>> _cache = {};

  Future<List<StreamSource>> resolve(SportEvent event) async {
    if (event.sourceEventId == null || event.streams.isEmpty) {
      return event.streams;
    }

    final feeds = await _feeds(event.sourceEventId!);
    final byTitle = <String, _ResolvedFeed>{};
    for (final feed in feeds) {
      byTitle.putIfAbsent(_normalize(feed.title), () => feed);
    }

    return Future.wait(
      event.streams
          .map((stream) async {
            final feed = byTitle[_normalize(stream.channelName ?? stream.name)];
            if (feed == null) return stream;

            // Any .mpd is DASH; type 1 marks it CENC-protected. The key
            // pair rides along when present so ClearKey entries stay
            // playable, while unkeyed ones are hidden by the picker.
            final isDashUrl = feed.url.toLowerCase().contains('.mpd');
            final isDrmType = StreamHeaderParser.isDrmType(feed.type);
            final isRedirect = StreamHeaderParser.isEmbedType(feed.type);

            return stream.copyWith(
              url: feed.url,
              headers: isRedirect ? const <String, String>{} : feed.headers,
              kind: isDashUrl
                  ? StreamKind.dash
                  : (isRedirect ? StreamKind.embed : StreamKind.hls),
              requiresDrm: isDrmType && isDashUrl,
              drmLicense: isDrmType && isDashUrl && feed.api.trim().isNotEmpty
                  ? feed.api
                  : null,
              isEmbed: isRedirect && !isDashUrl,
            );
          })
          .toList(growable: false),
    );
  }

  /// Playlists from this feed are short-lived — drop cached URLs before a
  /// user opens a stream so they get a freshly signed one.
  void invalidate() => _cache.clear();

  Future<List<_ResolvedFeed>> _feeds(String eventId) {
    final cached = _cache[eventId];
    if (cached != null) return cached;

    final future = _fetchFeeds(eventId)
        .catchError((Object _) => <_ResolvedFeed>[]);
    _cache[eventId] = future;
    return future;
  }

  /// Gateway channel files are minted fresh per session; the plaintext
  /// catalogue is a republished snapshot whose URLs expire within hours
  /// (403), so gateways win and plaintext is only the cipher-rotation
  /// fallback. DudeTV and SportzX share the same event-id space.
  Future<List<dynamic>?> _gatewayChannels(String eventId) async {
    for (final gateway in SourceEndpoints.sportzXGateways) {
      for (final suffix in <String>['$eventId.json', '${eventId}e.json']) {
        try {
          final response = await _api
              .getJson('${gateway}channels/$suffix')
              .timeout(const Duration(seconds: 8));
          final data = response is Map ? response['data']?.toString() : null;
          if (data == null || data.isEmpty) continue;
          final parsed = SportzXCrypto.decode(data);
          if (parsed is List && parsed.isNotEmpty) return parsed;
        } catch (_) {}
      }
    }
    return null;
  }

  Future<List<_ResolvedFeed>> _fetchFeeds(String eventId) async {
    final raw =
        await _gatewayChannels(eventId) ??
        await _api.getJsonList(
          SourceEndpoints.dudeTvChannel(int.tryParse(eventId) ?? 0),
        );
    return raw.whereType<Map>().map((item) {
      final map = Map<String, dynamic>.from(item);
      // DudeTV and SportzX share the same upstream Android app; its client
      // sends a Dalvik UA and adds no Referer/Origin of its own.
      final link = StreamHeaderParser.parse(
        map['link']?.toString() ?? '',
        userAgent: StreamHeaderParser.dalvikUa,
        addContextDefaults: false,
      );
      return _ResolvedFeed(
        map['title']?.toString() ?? '',
        link.url,
        map['api']?.toString() ?? '',
        map['type']?.toString() ?? '',
        link.headers,
      );
    }).toList();
  }

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim();
}
