import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/domain/services/event_popularity.dart';

SportEvent _event(
  String id, {
  int streams = 1,
  int sources = 1,
  EventStatus status = EventStatus.upcoming,
  String? home,
  DateTime? start,
}) {
  return SportEvent(
    id: id,
    title: id,
    sport: 'Football',
    homeTeam: home,
    awayTeam: 'Away',
    startTime: start ?? DateTime(2026, 11, 24, 20),
    status: status,
    streams: List<StreamSource>.generate(
      streams,
      (i) => StreamSource(
        id: '$id:s$i',
        name: 'S$i',
        url: 'https://e.test/$i.m3u8',
      ),
    ),
    sourceIds: List<String>.generate(sources, (i) => 'src$i'),
  );
}

void main() {
  test('more streams and providers means a higher score', () {
    final small = _event('small', streams: 1, sources: 1);
    final big = _event('big', streams: 5, sources: 4);
    expect(
      EventPopularity.score(big),
      greaterThan(EventPopularity.score(small)),
    );
  });

  test('live games sort ahead of finished games with many streams', () {
    final finished = _event(
      'finished',
      streams: 40,
      sources: 8,
      status: EventStatus.finished,
    );
    final live = _event(
      'live',
      streams: 2,
      sources: 1,
      status: EventStatus.live,
    );
    final sorted = EventPopularity.sort([finished, live]);
    expect(sorted.first.id, 'live');
  });

  test('live games are boosted', () {
    final normal = _event('normal');
    final live = _event('live', status: EventStatus.live);
    expect(
      EventPopularity.score(live),
      greaterThan(EventPopularity.score(normal)),
    );
  });

  test('sorts most-viewed first regardless of input order', () {
    final sorted = EventPopularity.sort(<SportEvent>[
      _event('quiet', streams: 1, start: DateTime(2026, 11, 24, 18)),
      _event('huge', streams: 8, sources: 5, start: DateTime(2026, 11, 24, 23)),
      _event(
        'medium',
        streams: 3,
        sources: 2,
        start: DateTime(2026, 11, 24, 19),
      ),
    ]);
    expect(sorted.map((e) => e.id).toList(), <String>[
      'huge',
      'medium',
      'quiet',
    ]);
  });

  test('equal scores fall back to the earliest kickoff', () {
    final sorted = EventPopularity.sort(<SportEvent>[
      _event('later', start: DateTime(2026, 11, 24, 21)),
      _event('sooner', start: DateTime(2026, 11, 24, 19)),
    ]);
    expect(sorted.first.id, 'sooner');
  });
}
