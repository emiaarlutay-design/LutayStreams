import 'package:intl/intl.dart';

import '../../core/utils/string_utils.dart';
import '../../data/models/sport_event.dart';

/// Short status text shown on event cards.
///
/// Live: how long the match has been running.
/// Finished: the final score (unless spoiler-free mode is on).
/// Upcoming: kickoff time and a live countdown.
abstract final class EventStatusLabel {
  static final DateFormat _dateFormat = DateFormat('dd MMM, h:mm a');

  static String forEvent(
    SportEvent event,
    DateTime now, {
    required bool showScore,
  }) {
    switch (event.status) {
      case EventStatus.live:
        final elapsed = now.difference(event.startTime);
        if (elapsed.inSeconds < 60) return 'Just started';
        return 'Started ${StringUtils.compactDuration(elapsed)} ago';

      case EventStatus.finished:
        if (!showScore || event.homeScore == null || event.awayScore == null) {
          return 'Final';
        }
        return 'Final ${event.homeScore} : ${event.awayScore}';

      case EventStatus.upcoming:
        final remaining = event.startTime.difference(now);
        if (remaining.isNegative) return 'Starting soon';
        return 'Starts in ${StringUtils.compactDuration(remaining)}';

      case EventStatus.unknown:
        return _dateFormat.format(event.startTime.toLocal());
    }
  }
}
