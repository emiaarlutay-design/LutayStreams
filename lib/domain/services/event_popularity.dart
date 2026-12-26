import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';

/// Orders fixtures by likely viewership.
///
/// Feeds expose no viewer counts, so coverage is the best available proxy:
/// how many playable streams and distinct providers carry a match, boosted
/// for live games and the best available quality. Ties fall back to the
/// earliest kickoff.
abstract final class EventPopularity {
  static int score(SportEvent event) {
    var value = event.sourceIds.length * 8;
    var bestQuality = 0;
    for (final stream in event.streams) {
      if (stream.hasUrl) value += 12;
      if (stream.quality.rank > bestQuality) {
        bestQuality = stream.quality.rank;
      }
    }
    value += bestQuality ~/ 50;

    if (event.isLive) value += 30;
    return value;
  }

  /// Most-viewed first, least-viewed last, regardless of the source order.
  static List<SportEvent> sort(Iterable<SportEvent> events) {
    // Score each fixture once instead of recomputing it on every comparison.
    final scored = <_ScoredEvent>[
      for (final event in events) _ScoredEvent(event, score(event)),
    ];
    scored.sort((a, b) {
      // Live fixtures always outrank finished ones, however many old feeds
      // still carry the finished match.
      final byStatus = a.event.status.sortOrder.compareTo(
        b.event.status.sortOrder,
      );
      if (byStatus != 0) return byStatus;
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.event.startTime.compareTo(b.event.startTime);
    });
    return [for (final item in scored) item.event];
  }
}

class _ScoredEvent {
  const _ScoredEvent(this.event, this.score);

  final SportEvent event;
  final int score;
}
