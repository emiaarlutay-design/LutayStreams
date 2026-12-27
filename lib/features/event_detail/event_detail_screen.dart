import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/platform/platform_detector.dart';
import '../../core/router/app_router.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/providers.dart';
import '../../domain/services/event_aggregation_service.dart';
import '../../shared/widgets/feedback_states.dart';
import '../../shared/widgets/live_badge.dart';
import '../../shared/widgets/team_crest.dart';

final resolvedStreamsProvider =
    FutureProvider.family<List<StreamSource>, String>((ref, eventId) async {
      final events = await ref.watch(eventsProvider.future);
      final event = events.firstWhere(
        (item) => item.id == eventId,
        orElse: () => throw StateError('Event not found'),
      );
      try {
        final resolved = await ref.watch(streamResolverProvider).resolve(event);
        return EventAggregationService.rankStreams(
          resolved.where(
            (stream) =>
                stream.isSupportedOnDevice &&
                (!stream.requiresDrm || stream.hasClearKey),
          ),
        );
      } catch (_) {
        // Upstream resolver hiccups must not erase the sources we already know.
        return EventAggregationService.rankStreams(
          event.streams.where(
            (stream) =>
                stream.isSupportedOnDevice &&
                (!stream.requiresDrm || stream.hasClearKey),
          ),
        );
      }
    });

/// Resolves [eventId]'s ranked sources and packages the best-first player
/// arguments, or null when nothing is playable yet (upcoming fixtures, or
/// resolution hiccups — callers fall back to the detail screen then).
Future<PlayerRouteArgs?> bestSourceArgs(WidgetRef ref, String eventId) async {
  try {
    final streams = await ref.read(resolvedStreamsProvider(eventId).future);
    if (streams.isEmpty) return null;
    final events = await ref.read(eventsProvider.future);
    final index = events.indexWhere((item) => item.id == eventId);
    if (index < 0) return null;
    return PlayerRouteArgs(event: events[index], streams: streams);
  } catch (_) {
    return null;
  }
}

class EventDetailScreen extends ConsumerWidget {
  const EventDetailScreen({required this.eventId, super.key});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncEvents = ref.watch(eventsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Match centre')),
      body: Focus(
        child: asyncEvents.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(20),
            child: LoadingState(rows: 4),
          ),
          error: (error, _) => EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load this event',
            message: error.toString(),
            action: ElevatedButton(
              onPressed: () => ref.invalidate(eventsProvider),
              child: const Text('Try again'),
            ),
          ),
          data: (events) {
            final index = events.indexWhere((item) => item.id == eventId);
            if (index < 0) {
              return const EmptyState(
                icon: Icons.event_busy_outlined,
                title: 'Event not found',
                message: 'The match is no longer in the feed.',
              );
            }
            final event = events[index];
            final resolvedAsync = ref.watch(resolvedStreamsProvider(eventId));
            final hideScores = ref.watch(settingsProvider).hideScores;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  event.league ?? event.sport,
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                            .withValues(alpha: 0.6),
                                      ),
                                ),
                              ),
                              if (event.isLive) const LiveBadge(),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _TeamColumn(
                                name: event.homeTeam ?? 'TBD',
                                logo: event.homeLogo,
                                score: hideScores ? null : event.homeScore,
                              ),
                              if (event.isLive)
                                const Text(
                                  'VS',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 18,
                                  ),
                                )
                              else
                                _Countdown(start: event.startTime),
                              _TeamColumn(
                                name: event.awayTeam ?? 'TBD',
                                logo: event.awayLogo,
                                score: hideScores ? null : event.awayScore,
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          if (event.venue != null)
                            Text(
                              event.venue!,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  autofocus: true,
                                  onPressed: () => _play(context, ref),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: const Text('Watch'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Text(
                        'SOURCES',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${resolvedAsync.value?.length ?? 0} available',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  resolvedAsync.when(
                    loading: () => const LoadingState(rows: 3),
                    error: (error, _) => EmptyState(
                      icon: Icons.source_outlined,
                      title: 'No streams resolved',
                      message: error.toString(),
                    ),
                    data: (streams) {
                      if (streams.isEmpty) {
                        return const EmptyState(
                          icon: Icons.source_outlined,
                          title: 'No sources yet',
                          message: 'Sources usually appear close to kick-off.',
                        );
                      }
                      return Column(
                        children: [
                          for (var i = 0; i < streams.length; i++)
                            _SourceTile(
                              source: streams[i],
                              onPlay: () => context.push(
                                '/player',
                                extra: PlayerRouteArgs(
                                  event: event,
                                  streams: streams,
                                  initialIndex: i,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  _ChannelMatches(event: event),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    final args = await bestSourceArgs(ref, eventId);
    if (!context.mounted || args == null) return;
    context.push('/player', extra: args);
  }
}

/// IPTV channels are loaded only when the user opens an event, so the home
/// feed never waits on large M3U playlists.
class _ChannelMatches extends ConsumerWidget {
  const _ChannelMatches({required this.event});

  final SportEvent event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(eventChannelMatchesProvider(event.id));
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'YOUR CHANNELS',
          style: theme.textTheme.labelLarge?.copyWith(
            letterSpacing: 1.2,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        async.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
          error: (_, __) => const SizedBox.shrink(),
          data: (matches) {
            if (matches.isEmpty) {
              return Text(
                'No channel feeds matched this event.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              );
            }
            return Column(
              children: [
                for (final match in matches)
                  _ChannelTile(
                    name: match.channel.name,
                    group: match.channel.group,
                    onTap: () => context.push(
                      '/player',
                      extra: PlayerRouteArgs(
                        event: event,
                        streams: [match.channel.toStreamSource()],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// A channel match row with a visible remote-focus border.
class _ChannelTile extends StatefulWidget {
  const _ChannelTile({
    required this.name,
    required this.group,
    required this.onTap,
  });

  final String name;
  final String group;
  final VoidCallback onTap;

  @override
  State<_ChannelTile> createState() => _ChannelTileState();
}

class _ChannelTileState extends State<_ChannelTile> {
  final FocusNode _node = FocusNode(debugLabel: 'channel-tile');
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _focused
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurface.withValues(alpha: 0),
          width: 2,
        ),
      ),
      child: Focus(
        onFocusChange: _handleFocus,
        child: ListTile(
          focusNode: _node,
          contentPadding: EdgeInsets.zero,
          title: Text(
            widget.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(widget.group),
          trailing: const Icon(Icons.play_circle_outline),
          onTap: widget.onTap,
        ),
      ),
    );
  }
}

class _TeamColumn extends StatelessWidget {
  const _TeamColumn({required this.name, required this.logo, this.score});

  final String name;
  final String? logo;
  final String? score;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          TeamCrest(url: logo, name: name, size: 64),
          const SizedBox(height: 10),
          Text(
            name,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          if (score != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                score!,
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
            ),
        ],
      ),
    );
  }
}

class _Countdown extends StatefulWidget {
  const _Countdown({required this.start});

  final DateTime start;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.start.difference(DateTime.now());
    if (remaining.isNegative) {
      return const Text(
        'NOW',
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
      );
    }
    final hours = remaining.inHours;
    final minutes = remaining.inMinutes.remainder(60);
    final seconds = remaining.inSeconds.remainder(60);
    return Text(
      hours > 0
          ? '${hours}h ${minutes.toString().padLeft(2, '0')}m'
          : '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}',
      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
    );
  }
}

class _SourceTile extends StatefulWidget {
  const _SourceTile({required this.source, required this.onPlay});

  final StreamSource source;
  final VoidCallback onPlay;

  @override
  State<_SourceTile> createState() => _SourceTileState();
}

class _SourceTileState extends State<_SourceTile> {
  final FocusNode _node = FocusNode(debugLabel: 'source-tile');
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = widget.source;
    final playable = source.canPlayOn(
      supportsWebView: PlatformDetector.supportsWebView,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      // Constant 2.5px side on both states (alpha differs) so gaining
      // focus never shifts layout.
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _focused
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurface.withValues(alpha: 0),
          width: 2.5,
        ),
      ),
      child: Focus(
        onFocusChange: _handleFocus,
        child: ListTile(
          focusNode: _node,
          // The whole card starts playback — no separate play button to hit.
          // Unplayable sources stay inert (and dimmed) instead of tappable.
          onTap: playable ? widget.onPlay : null,
          leading: CircleAvatar(
            backgroundColor: theme.colorScheme.surface,
            foregroundColor: theme.colorScheme.onSurface,
            child: Text(
              source.quality.label,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
            ),
          ),
          title: Text(
            source.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            [
              source.providerId,
              if (source.isIptv) 'IPTV',
              if (source.isEmbed) 'embed',
              if (source.requiresDrm && !source.hasClearKey) 'DRM',
              source.kind.label,
            ].join(' · '),
            style: theme.textTheme.labelSmall,
          ),
          trailing: Icon(
            Icons.play_circle_outline,
            size: 22,
            color: playable
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurface.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}
