import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/constants/league_badges.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/utils/league_filter.dart';

SportEvent _event(String sport, {String? league, String? logo}) => SportEvent(
  id: 'test',
  title: 'Test match',
  sport: sport,
  league: league,
  leagueLogo: logo,
  startTime: DateTime(2026, 11, 24),
);

void main() {
  test('uses the league name, falling back to the sport', () {
    expect(LeagueFilter.label(_event('Basketball', league: 'NBA')), 'NBA');
    expect(LeagueFilter.label(_event('Tennis')), 'Tennis');
    expect(LeagueFilter.label(_event('Sport', league: 'null')), 'Sport');
  });

  test('builds a stable filter key regardless of decoration', () {
    expect(
      LeagueFilter.key(_event('Football', league: 'English Premier League HD')),
      'epl',
    );
    expect(
      LeagueFilter.key(_event('Football', league: 'Premier  League')),
      'epl',
    );
    expect(LeagueFilter.key(_event('Football', league: 'EPL')), 'epl');
  });

  test('canonicalises provider league names to one label', () {
    final spanish = _event('Football', league: 'Spanish La Liga');
    final short = _event('Football', league: 'LaLiga');
    expect(LeagueFilter.label(spanish), 'LaLiga');
    expect(LeagueFilter.key(spanish), LeagueFilter.key(short));
    expect(
      LeagueFilter.label(_event('Football', league: 'La Liga 2')),
      'LaLiga 2',
    );
    expect(
      LeagueFilter.key(_event('Football', league: 'Egyptian Premier League')),
      isNot('epl'),
    );
  });

  test('finds curated badges and event-provided logos', () {
    expect(LeagueBadges.forLeague('Premier League'), isNotNull);
    expect(
      LeagueFilter.logo(_event('Basketball', league: 'NBA')),
      LeagueBadges.forLeague('NBA'),
    );
    const direct = 'https://example.com/league.png';
    expect(
      LeagueFilter.logo(
        _event('Football', league: 'Unknown Cup', logo: direct),
      ),
      direct,
    );
  });

  test('selects only fixtures happening today', () {
    final now = DateTime(2026, 11, 24, 10);
    final events = <SportEvent>[
      _event(
        'Football',
        league: 'Premier League',
      ).copyWith(startTime: DateTime(2026, 11, 24, 20)),
      _event(
        'Basketball',
        league: 'NBA',
      ).copyWith(startTime: DateTime(2026, 11, 25, 1)),
    ];
    final today = LeagueFilter.todays(events, now: now);
    expect(today, hasLength(1));
    expect(LeagueFilter.label(today.single), 'EPL');
  });

  test('ranks well-known competitions above obscure ones', () {
    expect(
      LeagueBadges.popularity('Premier League'),
      greaterThan(LeagueBadges.popularity('Some Local Cup')),
    );
    expect(
      LeagueBadges.popularity('NBA'),
      greaterThan(LeagueBadges.popularity('Eredivisie')),
    );
    expect(
      LeagueBadges.popularity('Eredivisie'),
      greaterThan(LeagueBadges.popularity('Some Local Cup')),
    );
  });

  test('puts UCL, tennis and cricket ahead of minor leagues', () {
    for (final name in <String>[
      'UEFA Champions League',
      'Champions League',
      'UCL',
      'Tennis',
      'Cricket',
    ]) {
      expect(
        LeagueBadges.popularity(name),
        greaterThan(LeagueBadges.popularity('Some Local Cup')),
        reason: '$name should be near the front',
      );
    }
  });

  test('ships bundled badges for competitions remote feeds omit', () {
    expect(LeagueBadges.forLeague('UCL'), 'asset:assets/leagues/ucl.png');
    expect(
      LeagueBadges.forLeague('AFC Champions League Elite'),
      'asset:assets/leagues/afc_champions.png',
    );
    expect(LeagueBadges.forLeague('Tennis'), 'asset:assets/leagues/atp.png');
    expect(
      LeagueBadges.forLeague('NCAAF'),
      'asset:assets/leagues/ncaa_football.png',
    );
    expect(
      LeagueBadges.forLeague('Brazilian Serie A'),
      'asset:assets/leagues/brazilian_serie_a.png',
    );
  });

  test('country-prefixed premier leagues are not treated as the EPL', () {
    expect(LeagueBadges.popularity('Egyptian Premier League'), 0);
    expect(
      LeagueBadges.popularity('Premier League'),
      greaterThan(LeagueBadges.popularity('Egyptian Premier League')),
    );
    expect(LeagueBadges.forLeague('Egyptian Premier League'), isNull);
    expect(
      LeagueBadges.resolve(
        'Egyptian Premier League',
        byLeague: const <String, String>{
          'English Premier League': 'https://example.com/epl.png',
        },
      ),
      isNull,
    );
  });

  test('fuzzy-matches logos from other sources', () {
    const badge = 'https://example.com/cup.png';
    final byLeague = <String, String>{'Rangers Cup 2026': badge};
    expect(
      LeagueBadges.resolve('Rangers Cup Final', byLeague: byLeague),
      badge,
    );
  });
}
