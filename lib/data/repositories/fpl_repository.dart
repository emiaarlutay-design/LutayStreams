import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/network/api_client.dart';
import '../models/fpl_models.dart';

final fplRepositoryProvider = Provider<FplRepository>((ref) {
  return FplRepository(ref.watch(apiClientProvider));
});

/// Keyless Fantasy Premier League data.
///
/// All endpoints are the public ones documented at
/// `fantasy.premierleague.com/api` — no key, no user account required.
class FplRepository {
  FplRepository(this._api);

  final ApiClient _api;

  static const String _base = 'https://fantasy.premierleague.com/api';
  static const Duration _staticTtl = Duration(minutes: 15);

  Map<String, dynamic>? _bootstrapCache;
  List<FplFixture>? _fixtureCache;
  DateTime? _staticAt;

  Future<Map<String, dynamic>> bootstrap() async {
    final cached = _bootstrapCache;
    if (cached != null &&
        _staticAt != null &&
        DateTime.now().difference(_staticAt!) < _staticTtl) {
      return cached;
    }
    final data = await _api.getJson('$_base/bootstrap-static/');
    if (data is! Map) throw StateError('FPL bootstrap returned no data');
    _bootstrapCache = Map<String, dynamic>.from(data);
    _staticAt = DateTime.now();
    _fixtureCache = null;
    return _bootstrapCache!;
  }

  Future<FplGameweek?> currentGameweek() async {
    final data = await bootstrap();
    final events = data['events'];
    if (events is! List) return null;
    final list = events
        .whereType<Map>()
        .map((e) => FplGameweek.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    for (final event in list) {
      if (event.isCurrent) return event;
    }
    for (final event in list) {
      if (event.isNext) return event;
    }
    return list.isEmpty ? null : list.last;
  }

  Future<List<FplGameweek>> gameweeks() async {
    final data = await bootstrap();
    final events = data['events'];
    if (events is! List) return const <FplGameweek>[];
    return events
        .whereType<Map>()
        .map((e) => FplGameweek.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<FplStandingsPage> standings(
    String leagueCode, {
    int maxPages = 10,
  }) async {
    final id = int.tryParse(leagueCode.trim());
    if (id == null || id <= 0) {
      throw const FormatException('Enter a numeric mini-league code');
    }

    FplLeague? league;
    final results = <FplStanding>[];
    for (var page = 1; page <= maxPages; page++) {
      final data = await _api.getJson(
        '$_base/leagues-classic/$id/standings/?page_standings=$page',
      );
      if (data is! Map) break;
      if (league == null && data['league'] is Map) {
        league = FplLeague.fromJson(
          Map<String, dynamic>.from(data['league'] as Map),
        );
      }
      final block = data['standings'];
      if (block is! Map) break;
      final rows = block['results'];
      if (rows is List) {
        for (final row in rows.whereType<Map>()) {
          results.add(FplStanding.fromJson(Map<String, dynamic>.from(row)));
        }
      }
      if (block['has_next'] != true) break;
    }
    if (league == null) {
      throw StateError('No mini-league found for code $leagueCode');
    }
    return FplStandingsPage(league: league, standings: results);
  }

  Future<List<FplSquadPlayer>> squad(int entryId, int gameweek) async {
    final data = await bootstrap();
    final players = <int, FplPlayer>{};
    final clubs = <int, FplClub>{};
    final positions = <int, FplPosition>{};

    for (final item
        in (data['elements'] as List? ?? const <dynamic>[]).whereType<Map>()) {
      final player = FplPlayer.fromJson(Map<String, dynamic>.from(item));
      players[player.id] = player;
    }
    for (final item
        in (data['teams'] as List? ?? const <dynamic>[]).whereType<Map>()) {
      final club = FplClub.fromJson(Map<String, dynamic>.from(item));
      clubs[club.id] = club;
    }
    for (final item
        in (data['element_types'] as List? ?? const <dynamic>[])
            .whereType<Map>()) {
      final position = FplPosition.fromJson(Map<String, dynamic>.from(item));
      positions[position.id] = position;
    }

    final picksData = await _api.getJson(
      '$_base/entry/$entryId/event/$gameweek/picks/',
    );
    final liveData = await _api.getJson('$_base/event/$gameweek/live/');

    final live = <int, Map<String, dynamic>>{};
    final liveElements = liveData is Map ? liveData['elements'] : null;
    if (liveElements is List) {
      for (final item in liveElements.whereType<Map>()) {
        final map = Map<String, dynamic>.from(item);
        final id = (map['id'] as num?)?.toInt();
        if (id != null) live[id] = map;
      }
    }

    final fixtures = await this.fixtures(gameweek);
    final fixtureByTeam = <int, FplFixture>{};
    for (final fixture in fixtures) {
      fixtureByTeam.putIfAbsent(fixture.homeTeamId, () => fixture);
      fixtureByTeam.putIfAbsent(fixture.awayTeamId, () => fixture);
    }

    final picks = picksData is Map ? picksData['picks'] : null;
    if (picks is! List) return const <FplSquadPlayer>[];

    final squad = <FplSquadPlayer>[];
    for (final item in picks.whereType<Map>()) {
      final pick = Map<String, dynamic>.from(item);
      final id = (pick['element'] as num?)?.toInt();
      if (id == null) continue;
      final player = players[id];
      if (player == null) continue;

      final statsRaw = live[id]?['stats'];
      final stats = statsRaw is Map
          ? Map<String, dynamic>.from(statsRaw)
          : null;
      final points =
          (stats?['total_points'] as num?)?.toInt() ?? player.eventPoints;
      final minutes = (stats?['minutes'] as num?)?.toInt() ?? player.minutes;
      final played = stats?['played'] == true || minutes > 0;

      final fixture = fixtureByTeam[player.teamId];
      String? opponent;
      var isHome = true;
      if (fixture != null) {
        isHome = fixture.homeTeamId == player.teamId;
        final opponentId = isHome ? fixture.awayTeamId : fixture.homeTeamId;
        opponent = clubs[opponentId]?.shortName;
      }

      squad.add(
        FplSquadPlayer(
          player: player,
          points: points,
          minutes: minutes,
          played: played,
          positionShort: positions[player.positionId]?.shortName ?? 'PLY',
          clubShort: clubs[player.teamId]?.shortName,
          pickPosition: (pick['position'] as num?)?.toInt() ?? 16,
          isCaptain: pick['is_captain'] == true,
          isViceCaptain: pick['is_vice_captain'] == true,
          multiplier: (pick['multiplier'] as num?)?.toInt() ?? 1,
          opponentShort: opponent,
          fixtureFinished: fixture?.finished ?? false,
          isHome: isHome,
        ),
      );
    }

    squad.sort((a, b) {
      final bench = (a.isBench ? 1 : 0).compareTo(b.isBench ? 1 : 0);
      if (bench != 0) return bench;
      final byPosition = a.player.positionId.compareTo(b.player.positionId);
      if (byPosition != 0) return byPosition;
      return b.points.compareTo(a.points);
    });
    return squad;
  }

  Future<List<FplFixture>> fixtures(int gameweek) async {
    final cached = _fixtureCache;
    if (cached != null &&
        _staticAt != null &&
        DateTime.now().difference(_staticAt!) < _staticTtl) {
      return cached.where((f) => f.event == gameweek).toList();
    }
    final data = await _api.getJson('$_base/fixtures/');
    if (data is! List) return const <FplFixture>[];
    _fixtureCache = data
        .whereType<Map>()
        .map((f) => FplFixture.fromJson(Map<String, dynamic>.from(f)))
        .toList(growable: false);
    return _fixtureCache!.where((f) => f.event == gameweek).toList();
  }
}
