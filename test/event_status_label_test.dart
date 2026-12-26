import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/utils/string_utils.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/domain/services/event_status_label.dart';

SportEvent _event(
  EventStatus status, {
  DateTime? start,
  String? homeScore,
  String? awayScore,
}) => SportEvent(
  id: 'test',
  title: 'Test',
  sport: 'Football',
  homeTeam: 'Home',
  awayTeam: 'Away',
  homeScore: homeScore,
  awayScore: awayScore,
  startTime: start ?? DateTime(2026, 11, 24, 20),
  status: status,
);

void main() {
  final now = DateTime(2026, 11, 24, 20, 35);

  test('live matches show how long they have been running', () {
    expect(
      EventStatusLabel.forEvent(
        _event(EventStatus.live, start: DateTime(2026, 11, 24, 20, 12)),
        now,
        showScore: true,
      ),
      'Started 23m ago',
    );
    expect(
      EventStatusLabel.forEvent(
        _event(EventStatus.live, start: DateTime(2026, 11, 24, 20, 35)),
        now,
        showScore: true,
      ),
      'Just started',
    );
  });

  test('finished matches show the final score unless scores are hidden', () {
    final finished = _event(
      EventStatus.finished,
      homeScore: '2',
      awayScore: '1',
    );
    expect(
      EventStatusLabel.forEvent(finished, now, showScore: true),
      'Final 2 : 1',
    );
    expect(EventStatusLabel.forEvent(finished, now, showScore: false), 'Final');
  });

  test('upcoming matches show a ticking countdown', () {
    expect(
      EventStatusLabel.forEvent(
        _event(EventStatus.upcoming, start: DateTime(2026, 11, 24, 22, 5)),
        now,
        showScore: true,
      ),
      'Starts in 1h 30m',
    );
    expect(
      EventStatusLabel.forEvent(
        _event(EventStatus.upcoming, start: DateTime(2026, 11, 24, 20, 34)),
        now,
        showScore: true,
      ),
      'Starting soon',
    );
  });

  test('formats compact durations', () {
    expect(StringUtils.compactDuration(const Duration(minutes: 45)), '45m');
    expect(
      StringUtils.compactDuration(const Duration(hours: 2, minutes: 5)),
      '2h 5m',
    );
    expect(
      StringUtils.compactDuration(const Duration(hours: 26, minutes: 10)),
      '1d 2h',
    );
  });
}
