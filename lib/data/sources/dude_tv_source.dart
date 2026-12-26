import 'package:intl/intl.dart';

import '../../core/constants/source_endpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../core/utils/string_utils.dart';
import '../models/sport_event.dart';
import '../models/stream_source.dart';
import 'event_source.dart';

/// Parses the public, refreshed JSON feed republished by the
/// `STCREATIVE12/Sportzx-dudeapi` fork (the original `mdjamsad9/dudetvapi`
/// repository was taken down; the fork's GitHub Actions still refresh
/// `public_decrypted/` and raw.githubusercontent serves it).
///
/// Events carry a list of named "formats" but no direct URLs in the lazy
/// feed; those are resolved from `channels/{id}.json` by
/// `DudeTvStreamResolver`. The combined feed carries the decrypted links
/// inline and is preferred.
class DudeTvEventSource extends EventSource {
  const DudeTvEventSource(this._api);

  final ApiClient _api;

  @override
  String get id => 'dudetv';

  @override
  String get displayName => 'DUDE TV (priority)';

  @override
  String get description =>
      'Auto-refreshed community JSON feed with multi-source event formats.';

  @override
  SourceRole get role => SourceRole.streams;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    // The combined feed carries the actual decrypted channel links for every
    // event, avoiding the empty lazy-channel failures seen with events.json.
    try {
      final combined = await _api.getJsonList(
        SourceEndpoints.dudeTvEventsWithChannels,
      );
      if (combined.isNotEmpty) return _fromCombined(combined);
    } catch (_) {}
    final raw = await _api.getJsonList(SourceEndpoints.dudeTvEvents);
    final events = <SportEvent>[];

    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = map['id']?.toString();
      if (id == null || id.isEmpty) continue;

      final info = map['eventInfo'] is Map
          ? Map<String, dynamic>.from(map['eventInfo'] as Map)
          : <String, dynamic>{};

      final start = _parseDate(info['startTime'] as String?);
      if (start == null) continue;
      final end = _parseDate(info['endTime'] as String?);

      final formats = <dynamic>[
        if (map['formatsNew'] is List) ...map['formatsNew'] as List,
        if (map['formats'] is List) ...map['formats'] as List,
      ];

      final seen = <String>{};
      final streams = <StreamSource>[];
      for (var i = 0; i < formats.length; i++) {
        final format = formats[i];
        final title =
            (format is Map ? format['title'] : format)?.toString() ?? '';
        if (title.isEmpty || !seen.add(title)) continue;
        final rawLogo = format is Map ? format['logo']?.toString() : null;
        final logo = rawLogo == null || rawLogo.isEmpty ? null : rawLogo;
        streams.add(
          StreamSource(
            id: 'dudetv:$id:${seen.length - 1}',
            name: title,
            url: '', // filled in when the user opens the source list
            kind: StreamKind.hls,
            quality: StreamQualityX.parse(title),
            logo: logo,
            providerId: 'dudetv',
            providerPriority: 100,
            channelName: title,
          ),
        );
      }

      var teamA = _clean(info['teamA']);
      var teamB = _clean(info['teamB']);
      final eventName = StringUtils.cleanFeedText(
        info['eventName']?.toString() ?? map['title']?.toString(),
      );
      // Non-match rows often repeat the competition as both "teams".
      if (teamA != null &&
          teamB != null &&
          (teamA.toLowerCase() == teamB.toLowerCase() ||
              !StringUtils.isPlausibleTeam(teamA) ||
              !StringUtils.isPlausibleTeam(teamB))) {
        final parsed = StringUtils.teamsFromTitle(eventName);
        teamA = parsed.$1;
        teamB = parsed.$2;
      }

      events.add(
        SportEvent(
          id: 'dudetv:$id',
          title: eventName.isEmpty ? 'Event' : eventName,
          sport: StringUtils.cleanFeedText(map['cat']?.toString()).isEmpty
              ? 'Sport'
              : StringUtils.cleanFeedText(map['cat']?.toString()),
          league: _clean(map['cat']),
          homeTeam: teamA,
          awayTeam: teamB,
          homeLogo: _image(info['teamAFlag']),
          awayLogo: _image(info['teamBFlag']),
          thumbnail: _image(info['eventBanner']),
          startTime: start,
          endTime: end,
          status: _status(start, end),
          streams: streams,
          sourceIds: const ['dudetv'],
          sourceEventId: id,
        ),
      );
    }
    return events;
  }

  List<SportEvent> _fromCombined(List<dynamic> raw) {
    final events = <SportEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = map['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final info = map['eventInfo'] is Map
          ? Map<String, dynamic>.from(map['eventInfo'] as Map)
          : <String, dynamic>{};
      final start = _parseDate(info['startTime'] as String?);
      if (start == null) continue;
      final end = _parseDate(info['endTime'] as String?);
      final eventName = StringUtils.cleanFeedText(
        info['eventName']?.toString() ?? map['title']?.toString(),
      );
      var teamA = _clean(info['teamA']);
      var teamB = _clean(info['teamB']);
      if (teamA != null &&
          teamB != null &&
          (teamA.toLowerCase() == teamB.toLowerCase() ||
              !StringUtils.isPlausibleTeam(teamA) ||
              !StringUtils.isPlausibleTeam(teamB))) {
        final parsed = StringUtils.teamsFromTitle(eventName);
        teamA = parsed.$1;
        teamB = parsed.$2;
      }

      final streams = <StreamSource>[];
      final decoded = map['decoded_channels'];
      if (decoded is List) {
        for (var index = 0; index < decoded.length; index++) {
          final channel = decoded[index];
          if (channel is! Map) continue;
          final title = channel['title']?.toString() ?? 'Stream ${index + 1}';
          final link = channel['link']?.toString() ?? '';
          if (link.isEmpty) continue;
          final type = channel['type']?.toString() ?? '';
          final api = channel['api']?.toString() ?? '';
          final isEmbed = StreamHeaderParser.isEmbedType(type);
          // The part after '|' contains request headers, not part of the
          // media URL. The upstream Android client sends a Dalvik UA and no
          // contextual Referer/Origin unless the feed supplies them.
          final parsed = StreamHeaderParser.parse(
            link,
            userAgent: StreamHeaderParser.dalvikUa,
            addContextDefaults: false,
          );
          if (parsed.url.isEmpty) continue;
          // Any .mpd is DASH; type 1 marks it CENC-protected. Keep the
          // kid:key `api` pair so ClearKey entries stay playable.
          final isDashUrl = parsed.url.toLowerCase().contains('.mpd');
          final isDrmType = StreamHeaderParser.isDrmType(type);
          streams.add(
            StreamSource(
              id: 'dudetv:$id:$index',
              name: title,
              url: parsed.url,
              kind: isDashUrl
                  ? StreamKind.dash
                  : (isEmbed ? StreamKind.embed : StreamKind.hls),
              quality: StreamQualityX.parse(title),
              logo: channel['logo']?.toString().isEmpty == true
                  ? null
                  : channel['logo']?.toString(),
              providerId: 'dudetv',
              providerPriority: 100,
              channelName: title,
              requiresDrm: isDrmType && isDashUrl,
              drmLicense: isDrmType && isDashUrl && api.isNotEmpty ? api : null,
              headers: isEmbed ? const <String, String>{} : parsed.headers,
              isEmbed: isEmbed && !isDashUrl,
            ),
          );
        }
      }
      events.add(
        SportEvent(
          id: 'dudetv:$id',
          title: eventName.isEmpty ? 'Event' : eventName,
          sport: StringUtils.cleanFeedText(map['cat']?.toString()).isEmpty
              ? 'Sport'
              : StringUtils.cleanFeedText(map['cat']?.toString()),
          league: _clean(map['cat']),
          homeTeam: teamA,
          awayTeam: teamB,
          homeLogo: _image(info['teamAFlag']),
          awayLogo: _image(info['teamBFlag']),
          thumbnail: _image(info['eventBanner']),
          startTime: start,
          endTime: end,
          status: _status(start, end),
          streams: streams,
          sourceIds: const ['dudetv'],
          sourceEventId: id,
        ),
      );
    }
    return events;
  }

  static String? _clean(Object? value) {
    final text = StringUtils.cleanFeedText(value?.toString());
    if (text.isEmpty || text.toLowerCase() == 'null') return null;
    return text;
  }

  static String? _image(Object? value) {
    final text = _clean(value);
    return (text == null || text.isEmpty) ? null : text;
  }

  static DateTime? _parseDate(String? raw) {
    final text = _clean(raw);
    if (text == null) return null;
    try {
      return DateFormat('yyyy/MM/dd HH:mm:ss Z').parseUTC(text).toLocal();
    } catch (_) {
      try {
        return DateTime.parse(text).toLocal();
      } catch (_) {
        return null;
      }
    }
  }

  static EventStatus _status(DateTime start, DateTime? end) {
    final now = DateTime.now();
    if (now.isBefore(start)) return EventStatus.upcoming;
    if (end != null && now.isAfter(end)) return EventStatus.finished;
    return EventStatus.live;
  }
}
