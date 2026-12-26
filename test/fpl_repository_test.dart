import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/repositories/fpl_repository.dart';

class _FplStub implements HttpClientAdapter {
  const _FplStub(
    this.bootstrap,
    this.standings,
    this.picks,
    this.live,
    this.fixtures,
  );

  final Map<String, dynamic> bootstrap;
  final Map<String, dynamic> standings;
  final Map<String, dynamic> picks;
  final Map<String, dynamic> live;
  final List<dynamic> fixtures;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    Object data;
    if (url.contains('bootstrap-static')) {
      data = bootstrap;
    } else if (url.contains('standings')) {
      data = standings;
    } else if (url.contains('/picks/')) {
      data = picks;
    } else if (url.contains('/live/')) {
      data = live;
    } else if (url.contains('/fixtures/')) {
      data = fixtures;
    } else {
      throw StateError('Unexpected request: $url');
    }
    return ResponseBody.fromString(
      jsonEncode(data),
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const bootstrap = <String, dynamic>{
    'events': <dynamic>[
      <String, dynamic>{
        'id': 11,
        'name': 'Gameweek 11',
        'is_current': true,
        'is_next': false,
        'finished': true,
        'deadline_time': '2026-11-21T12:30:00Z',
      },
    ],
    'teams': <dynamic>[
      <String, dynamic>{
        'id': 1,
        'code': 3,
        'name': 'Arsenal',
        'short_name': 'ARS',
      },
      <String, dynamic>{
        'id': 7,
        'code': 11,
        'name': 'Chelsea',
        'short_name': 'CHE',
      },
    ],
    'element_types': <dynamic>[
      <String, dynamic>{
        'id': 1,
        'singular_name': 'Goalkeeper',
        'singular_name_short': 'GKP',
      },
    ],
    'elements': <dynamic>[
      <String, dynamic>{
        'id': 1,
        'code': 154561,
        'web_name': 'Raya',
        'first_name': 'David',
        'second_name': 'Raya',
        'team': 1,
        'team_code': 3,
        'element_type': 1,
        'total_points': 61,
        'event_points': 1,
        'minutes': 990,
        'now_cost': 63,
      },
      <String, dynamic>{
        'id': 2,
        'code': 155,
        'web_name': 'Bench',
        'first_name': 'Ben',
        'second_name': 'Bench',
        'team': 7,
        'team_code': 11,
        'element_type': 2,
        'total_points': 4,
        'event_points': 0,
        'minutes': 0,
        'now_cost': 40,
      },
    ],
  };

  const standings = <String, dynamic>{
    'league': <String, dynamic>{'id': 12345, 'name': 'Test League'},
    'standings': <String, dynamic>{
      'has_next': false,
      'page': 1,
      'results': <dynamic>[
        <String, dynamic>{
          'entry': 99,
          'entry_name': 'Test FC',
          'player_name': 'A Manager',
          'rank': 2,
          'last_rank': 5,
          'total': 500,
          'event_total': 42,
        },
      ],
    },
  };

  const picks = <String, dynamic>{
    'picks': <dynamic>[
      <String, dynamic>{
        'element': 1,
        'position': 1,
        'multiplier': 2,
        'is_captain': true,
        'is_vice_captain': false,
      },
      <String, dynamic>{
        'element': 2,
        'position': 12,
        'multiplier': 1,
        'is_captain': false,
        'is_vice_captain': false,
      },
    ],
  };

  const live = <String, dynamic>{
    'elements': <dynamic>[
      <String, dynamic>{
        'id': 1,
        'stats': <String, dynamic>{
          'total_points': 8,
          'minutes': 90,
          'played': true,
        },
      },
      <String, dynamic>{
        'id': 2,
        'stats': <String, dynamic>{
          'total_points': 0,
          'minutes': 0,
          'played': false,
        },
      },
    ],
  };

  const fixtures = <dynamic>[
    <String, dynamic>{
      'id': 1,
      'event': 11,
      'team_h': 1,
      'team_a': 7,
      'finished': true,
      'started': true,
      'team_h_score': 2,
      'team_a_score': 0,
      'kickoff_time': '2026-11-22T15:00:00Z',
    },
  ];

  FplRepository repository() => FplRepository(
    ApiClient(
      dio: Dio()
        ..httpClientAdapter = const _FplStub(
          bootstrap,
          standings,
          picks,
          live,
          fixtures,
        ),
    ),
  );

  test('parses standings with gameweek and total points', () async {
    final page = await repository().standings('12345');
    expect(page.league.name, 'Test League');
    expect(page.standings, hasLength(1));
    expect(page.standings.single.eventTotal, 42);
    expect(page.standings.single.total, 500);
    expect(page.standings.single.movement, 3);
  });

  test('rejects non-numeric league codes', () async {
    expect(repository().standings('abc'), throwsA(isA<FormatException>()));
  });

  test(
    'builds a squad with points, club, fixture and captain multiplier',
    () async {
      final squad = await repository().squad(99, 11);
      expect(squad, hasLength(2));
      expect(squad.first.isBench, isFalse);
      expect(squad.last.isBench, isTrue);
      final player = squad.first;
      expect(player.player.webName, 'Raya');
      expect(player.points, 8);
      expect(player.clubShort, 'ARS');
      expect(player.positionShort, 'GKP');
      expect(player.isCaptain, isTrue);
      expect(player.multiplier, 2);
      expect(player.opponentShort, 'CHE');
      expect(player.fixtureFinished, isTrue);
      expect(player.fixtureLabel, 'vs CHE · FT');
      expect(player.played, isTrue);
    },
  );

  test('identifies the current gameweek', () async {
    final week = await repository().currentGameweek();
    expect(week?.id, 11);
    expect(week?.name, 'Gameweek 11');
  });
}
