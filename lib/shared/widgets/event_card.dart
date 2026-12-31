import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/sport_event.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/utils/league_filter.dart';
import '../../domain/providers.dart';
import '../../domain/services/event_status_label.dart';
import '../../features/event_detail/event_detail_screen.dart';
import '../../shared/widgets/sport_circle.dart';
import 'live_badge.dart';
import 'network_avatar.dart';
import 'team_crest.dart';

class EventCard extends ConsumerStatefulWidget {
  /// Content-driven row height for Home and the Multiview picker grids: the
  /// card's intrinsic content is ~166px, so a fixed aspect ratio left ~80px
  /// of dead space under every card on wide screens.
  static const double gridExtent = 172;

  const EventCard({
    required this.event,
    this.width = 280,
    this.compact = false,
    this.onTap,
    this.autofocus = false,
    super.key,
  });

  final SportEvent event;
  final double width;
  final bool compact;

  /// Requests focus on mount (first card in a TV grid/picker).
  final bool autofocus;

  /// Overrides the default tap behaviour (open detail / auto-play).
  final VoidCallback? onTap;

  @override
  ConsumerState<EventCard> createState() => _EventCardState();
}

class _EventCardState extends ConsumerState<EventCard> {
  bool _focused = false;

  // The card body is built once per (event, width, showScore) and reused
  // across focus toggles, clock ticks and unrelated rebuilds: handing the
  // identical widget instance back lets Flutter skip the whole subtree
  // (images, FittedBox layout, texts) on focus changes — the most
  // frequent interaction on TV.
  Widget? _content;
  bool? _builtShowScore;

  /// With Auto-play best source on, tapping a match goes straight to the
  /// player at its best source; otherwise the detail screen opens as usual.
  Future<void> _open() async {
    final event = widget.event;
    if (!ref.read(settingsProvider).autoPlayBest) {
      context.push('/event/${event.id}');
      return;
    }
    // The dialog lives on the root navigator (showDialog default); the
    // card's own navigator is the shell's, and popping that would remove
    // the shell route itself.
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      ),
    );
    final args = await bestSourceArgs(ref, event.id);
    if (!mounted) return;
    navigator.pop();
    if (args == null) {
      context.push('/event/${event.id}');
      return;
    }
    context.push('/player', extra: args);
  }

  @override
  void didUpdateWidget(covariant EventCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event != widget.event || oldWidget.width != widget.width) {
      _content = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hideScores = ref.watch(
      settingsProvider.select((settings) => settings.hideScores),
    );
    final showScore = !hideScores && widget.event.hasTeams;
    if (_content == null || _builtShowScore != showScore) {
      _content = _EventCardContent(event: widget.event, showScore: showScore);
      _builtShowScore = showScore;
    }

    return Focus(
      debugLabel: 'event-card',
      autofocus: widget.autofocus,
      // The InkWell below is a separate focusable, so ENTER on this node
      // (the autofocus target) would otherwise do nothing on TV remotes.
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          (widget.onTap ?? _open)();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        if (focused) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
          );
        }
      },
      child: AnimatedScale(
        scale: _focused ? AppTheme.tvFocusScale : 1,
        duration: const Duration(milliseconds: 140),
        child: SizedBox(
          width: widget.width,
          child: InkWell(
            onTap: widget.onTap ?? _open,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: _focused
                      ? theme.colorScheme.onSurface
                      : theme.dividerColor,
                  width: _focused ? 2 : 1,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    theme.colorScheme.surface,
                    theme.colorScheme.surface.withValues(alpha: 0.6),
                  ],
                ),
              ),
              child: _content!,
            ),
          ),
        ),
      ),
    );
  }
}

/// The card body below the focus chrome. Stateless and cached by
/// [_EventCardState] so focus/clock rebuilds skip it entirely; only the
/// [_StatusLine] leaf subscribes to the shared clock.
class _EventCardContent extends StatelessWidget {
  const _EventCardContent({required this.event, required this.showScore});

  final SportEvent event;
  final bool showScore;

  static final DateFormat _timeFormat = DateFormat('dd MMM, h:mm a');

  static String _timeLabel(SportEvent event) =>
      _timeFormat.format(event.startTime.toLocal());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceCount = event.streams.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      // Scale down slightly when the cell (aspect-ratio sized)
      // is shorter than the content — e.g. large TV font scales —
      // instead of overflowing the card's bottom edge. The width
      // is pinned so the bottom row's Spacer stays bounded.
      child: LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: constraints.maxWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    NetworkAvatar(
                      url: LeagueFilter.logo(event),
                      label: LeagueFilter.label(event),
                      size: 22,
                      icon: iconFor(event.sportType),
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        LeagueFilter.label(event),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                    if (event.isLive)
                      const LiveBadge()
                    else if (event.status == EventStatus.finished)
                      const LiveBadge(finished: true)
                    else
                      Text(
                        _timeLabel(event),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _TeamRow(
                  name: event.homeTeam ?? 'TBD',
                  logo: event.homeLogo,
                  score: showScore ? event.homeScore : null,
                  live: event.isLive,
                ),
                const SizedBox(height: 9),
                _TeamRow(
                  name: event.awayTeam ?? 'TBD',
                  logo: event.awayLogo,
                  score: showScore ? event.awayScore : null,
                  live: false,
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _StatusLine(event: event, showScore: showScore),
                ),
                Row(
                  children: [
                    for (
                      var i = 0;
                      i < (sourceCount > 3 ? 3 : sourceCount);
                      i++
                    )
                      Padding(
                        padding: EdgeInsets.only(
                          right: i == (sourceCount > 3 ? 2 : sourceCount - 1)
                              ? 8
                              : 0,
                        ),
                        child: CircleAvatar(
                          radius: 8,
                          backgroundColor: theme.colorScheme.onSurface
                              .withValues(alpha: 0.16),
                          child: Icon(
                            Icons.source_outlined,
                            size: 9,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                      ),
                    Text(
                      '$sourceCount Servers',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The one line that depends on the shared clock. Isolated so the 30s
/// tick rebuilds only this Text, not the whole card. Finished labels
/// don't use `now` at all, so they don't even subscribe.
class _StatusLine extends ConsumerWidget {
  const _StatusLine({required this.event, required this.showScore});

  final SportEvent event;
  final bool showScore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final now = event.status == EventStatus.finished
        ? DateTime.now()
        : (ref.watch(clockProvider).value ?? DateTime.now());
    return Text(
      EventStatusLabel.forEvent(event, now, showScore: showScore),
      style: theme.textTheme.labelSmall?.copyWith(
        fontWeight: event.isLive ? FontWeight.w700 : null,
        color: theme.colorScheme.onSurface.withValues(
          alpha: event.isLive ? 0.85 : 0.55,
        ),
      ),
    );
  }
}

class _TeamRow extends StatelessWidget {
  const _TeamRow({
    required this.name,
    required this.logo,
    required this.score,
    required this.live,
  });

  final String name;
  final String? logo;
  final String? score;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        TeamCrest(url: logo, name: name, size: 26),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
        ),
        if (score != null)
          Text(
            score!,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
        if (live)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 15,
              color: theme.colorScheme.onSurface,
            ),
          ),
      ],
    );
  }
}
