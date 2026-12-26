import 'package:intl/intl.dart';

import '../../core/constants/source_endpoints.dart';
import '../../core/network/api_client.dart';
import '../models/sport_event.dart';
import 'event_source.dart';

/// Free metadata provider (key `3`). No streams — used for schedule/crests.
class TheSportsDbEventSource extends EventSource {
  const TheSportsDbEventSource(this._api);

  final ApiClient _api;

  @override
  String get id => 'thesportsdb';

  @override
  String get displayName => 'TheSportsDB';

  @override
  String get description =>
      'Free fixtures, scores, league badges and artwork. Metadata only.';

  @override
  SourceRole get role => SourceRole.metadata;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    // Keep this cheap: metadata is enrichment, not the primary feed.
    final now = DateTime.now();
    final days = <DateTime>[now];
    const sports = <String>[
      'Soccer',
      'Basketball',
      'Cricket',
      'American Football',
    ];

    final futures = <Future<List<SportEvent>>>[];
    for (final day in days) {
      final formatted = DateFormat('yyyy-MM-dd').format(day);
      for (final sport in sports) {
        futures.add(_fetchDay(formatted, sport));
      }
    }

    final results = await Future.wait(futures, eagerError: false);
    return results.expand((events) => events).toList();
  }

  Future<List<SportEvent>> _fetchDay(String day, String sport) async {
    try {
      final raw = await _api.getJson(
        SourceEndpoints.theSportsDbByDay(day, sport),
      );
      final events = raw is Map && raw['events'] is List
          ? raw['events'] as List
          : const <dynamic>[];
      return events.whereType<Map>().map((item) {
        final map = Map<String, dynamic>.from(item);
        return SportEvent(
          id: 'thesportsdb:${map['idEvent']}',
          title: map['strEvent']?.toString() ?? 'Event',
          sport: map['strSport']?.toString() ?? sport,
          league: map['strLeague']?.toString(),
          leagueLogo: _image(map['strLeagueBadge']),
          homeTeam: map['strHomeTeam']?.toString(),
          awayTeam: map['strAwayTeam']?.toString(),
          homeScore: map['intHomeScore']?.toString(),
          awayScore: map['intAwayScore']?.toString(),
          startTime: _parseStart(
            map['dateEvent']?.toString(),
            map['strTime']?.toString(),
          ),
          status: EventStatusX.parse(map['strStatus']?.toString() ?? ''),
          homeLogo: map['strHomeTeamBadge']?.toString(),
          awayLogo: map['strAwayTeamBadge']?.toString(),
          thumbnail: map['strThumb']?.toString(),
          venue: map['strVenue']?.toString(),
          sourceIds: const ['thesportsdb'],
        );
      }).toList();
    } catch (_) {
      return const <SportEvent>[];
    }
  }

  static String? _image(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty || text == 'null') return null;
    return text.replaceAll(r'\/', '/');
  }

  static DateTime _parseStart(String? date, String? time) {
    final day = date ?? '';
    final clock = (time ?? '00:00:00').trim();
    try {
      return DateFormat('yyyy-MM-dd HH:mm:ss')
          .parseUTC('$day $clock')
          .toLocal();
    } catch (_) {
      try {
        return DateFormat('yyyy-MM-dd').parseUTC(day).toLocal();
      } catch (_) {
        return DateTime.now();
      }
    }
  }
}
