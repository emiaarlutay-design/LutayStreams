import 'dart:convert';

import '../../core/constants/source_endpoints.dart';
import '../../core/crypto/ak47_crypto.dart';
import '../../core/network/api_client.dart';
import '../../core/utils/string_utils.dart';
import '../models/sport_event.dart';
import '../models/stream_source.dart';
import '../sources/m3u_playlist_source.dart';
import 'event_source.dart';

/// AK47's encrypted events feed plus its two public M3U mirrors.
///
/// The events host has been intermittently unavailable; the playlist feeds
/// still provide 24/7 sports channels when it is down.
class Ak47Source extends EventSource {
  const Ak47Source(this._api);

  final ApiClient _api;

  @override
  String get id => 'ak47';

  @override
  String get displayName => 'AK47 Live';

  @override
  String get description =>
      'Encrypted events feed and public sports playlists.';

  @override
  SourceRole get role => SourceRole.streams;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    final events = <SportEvent>[];
    try {
      final body = await _api.getText(
        SourceEndpoints.ak47Events,
        headers: const <String, String>{'User-Agent': 'okhttp/4.9.2'},
      );
      final decoded = Ak47Crypto.decrypt(body);
      if (decoded is List) events.addAll(_events(decoded));
    } catch (_) {}

    for (final url in SourceEndpoints.ak47Playlists) {
      try {
        final channels = M3uPlaylistSource(
          _api,
          id: 'ak47pl',
          name: 'AK47',
          url: url,
          // This is an events playlist, not a 24/7 channel list. Every "vs"
          // row is a fixture; non-match rows are dropped by _splitTeams.
          sportsOnly: false,
          defaultHeaders: const <String, String>{
            'Referer': 'http://www.fawanews.sc/',
            'Origin': 'http://www.fawanews.sc',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                'AppleWebKit/537.36 (KHTML, like Gecko) '
                'Chrome/128.0.0.0 Safari/537.36',
          },
          dropDrm: true,
        );
        for (final channel in await channels.fetch()) {
          // The old events endpoint is gone; the playlist carries real
          // fixtures as "Team A vs Team B" rows. Skip generic 24/7 channels.
          final teams = _splitTeams(channel.name);
          if (teams == null) continue;
          events.add(
            SportEvent(
              id: 'ak47:ch:${channel.id}',
              title: StringUtils.cleanFeedText(channel.name),
              sport: _sportFromGroup(channel.group),
              league: StringUtils.cleanFeedText(channel.group),
              homeTeam: teams.$1,
              awayTeam: teams.$2,
              startTime: _undated(),
              status: EventStatus.finished,
              streams: [
                StreamSource(
                  id: 'ak47:pl:${channel.id}',
                  name: channel.name,
                  url: channel.url,
                  kind: StreamKind.hls,
                  quality: StreamQualityX.parse(channel.name),
                  logo: channel.logo,
                  providerId: 'ak47',
                  providerPriority: 55,
                  headers: channel.headers,
                ),
              ],
              sourceIds: const ['ak47'],
            ),
          );
        }
      } catch (_) {}
    }
    return events;
  }

  List<SportEvent> _events(List raw) {
    final result = <SportEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if (map['visible'] == false) continue;

      Object? decoded = map['event'];
      if (decoded is String) {
        try {
          decoded = jsonDecode(decoded);
        } catch (_) {
          continue;
        }
      }
      if (decoded is! Map) continue;
      final event = Map<String, dynamic>.from(decoded);

      final home = event['teamAName']?.toString();
      final away = event['teamBName']?.toString();
      if (home == null || away == null) continue;

      final linksPath =
          (event['linksPath']?.toString() ??
                  event['links']?.toString() ??
                  event['streamUrl']?.toString() ??
                  '')
              .trim();
      if (linksPath.isEmpty) continue;
      final start = _eventStart(event);
      if (start.isBefore(DateTime.now().subtract(const Duration(hours: 6)))) {
        continue;
      }

      final names = <String>[
        if (event['link_names'] is List)
          ...((event['link_names'] as List)
              .map((name) => name.toString().trim())
              .where((name) => name.isNotEmpty)),
      ];
      final upstream = linksPath.startsWith('http')
          ? linksPath
          : '${SourceEndpoints.ak47Base}/$linksPath';
      final streams = <StreamSource>[
        if (names.isEmpty)
          StreamSource(
            id: 'ak47:$linksPath',
            name: 'HD',
            url: upstream,
            kind: StreamKind.embed,
            providerId: 'ak47',
            providerPriority: 55,
            headers: const <String, String>{'User-Agent': 'okhttp/4.9.2'},
            isEmbed: true,
            channelName: 'HD',
          )
        else
          for (var index = 0; index < names.length; index++)
            StreamSource(
              id: 'ak47:$linksPath#$index',
              name: names[index],
              url: upstream,
              kind: StreamKind.embed,
              providerId: 'ak47',
              providerPriority: 55,
              headers: const <String, String>{'User-Agent': 'okhttp/4.9.2'},
              isEmbed: true,
              channelName: names[index],
            ),
      ];

      result.add(
        SportEvent(
          id: 'ak47:${event['id'] ?? '$home-$away'}',
          title: '$home vs $away',
          sport: event['category']?.toString() ?? 'Sport',
          league: event['categoryName']?.toString(),
          homeTeam: home,
          awayTeam: away,
          homeLogo: _image(event['teamALogo'] ?? event['tvgLogo']),
          awayLogo: _image(event['teamBLogo']),
          startTime: start,
          endTime: _eventEnd(event),
          status: EventStatus.live,
          streams: streams,
          sourceIds: const ['ak47'],
        ),
      );
    }
    return result;
  }

  static DateTime _undated() =>
      DateTime.now().subtract(const Duration(hours: 6));

  static DateTime _eventStart(Map<String, dynamic> event) {
    final raw =
        event['start_date']?.toString() ??
        event['starts_at']?.toString() ??
        event['start_time']?.toString() ??
        event['date']?.toString();
    if (raw == null || raw.isEmpty) return _undated();
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      final milliseconds = seconds > 100000000000 ? seconds : seconds * 1000;
      return DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      ).toLocal();
    }
    return DateTime.tryParse(raw) ?? _undated();
  }

  /// AK47 template events carry end_date/end_time (or an ends_at epoch).
  /// Without an end time, aggregation guesses the finish from a multi-hour
  /// window and finished matches linger as "live".
  static DateTime? _eventEnd(Map<String, dynamic> event) {
    final raw =
        event['ends_at']?.toString() ??
        event['end_date']?.toString() ??
        event['endDate']?.toString();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      final milliseconds = seconds > 100000000000 ? seconds : seconds * 1000;
      return DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      ).toLocal();
    }
    final time = event['end_time']?.toString() ?? event['endTime']?.toString();
    final text = time == null || time.isEmpty ? raw : '$raw $time';
    final iso = DateTime.tryParse(text) ?? DateTime.tryParse(raw);
    if (iso != null) return iso;
    final match = RegExp(
      r'^(\d{1,2})/(\d{1,2})/(\d{4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?',
    ).firstMatch(text.trim());
    if (match == null) return null;
    // Template feeds publish UTC times (see SportifySource._parseDate).
    return DateTime.utc(
      int.parse(match.group(3)!),
      int.parse(match.group(2)!),
      int.parse(match.group(1)!),
      int.parse(match.group(4) ?? '0'),
      int.parse(match.group(5) ?? '0'),
      int.parse(match.group(6) ?? '0'),
    ).toLocal();
  }

  static String? _image(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty || text == 'null' ? null : text;
  }

  static (String, String)? _splitTeams(String name) {
    final teams = StringUtils.teamsFromTitle(name);
    if (teams.$1 == null || teams.$2 == null) return null;
    return (teams.$1!, teams.$2!);
  }

  static String _sportFromGroup(String group) {
    final text = group.toLowerCase();
    if (text.contains('basket')) return 'Basketball';
    if (text.contains('football') || text.contains('soccer')) return 'Football';
    if (text.contains('cricket')) return 'Cricket';
    if (text.contains('hockey')) return 'Ice hockey';
    if (text.contains('nfl') || text.contains('americ')) {
      return 'American Football';
    }
    if (text.contains('tennis')) return 'Tennis';
    return 'Sport';
  }
}
