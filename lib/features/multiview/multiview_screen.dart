import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/network/dami_tv_proxy.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/router/app_router.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';
import '../../domain/providers.dart';
import '../../domain/services/event_aggregation_service.dart';
import '../../domain/services/multiview_controller.dart';
import '../../features/event_detail/event_detail_screen.dart';
import '../../features/player/backends/playback_backend.dart';
import '../../shared/widgets/event_card.dart';
import '../../shared/widgets/feedback_states.dart';

/// Multiview flow: pick live matches from the Home-style grid, then watch
/// them share the screen. Tapping a pane opens that match's player (source
/// switching + mute there); only one stream is audible at a time — the
/// active pane in the grid, or the fullscreen player while it is open.
class MultiviewScreen extends ConsumerWidget {
  const MultiviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(multiviewProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
        title: const Text('Multiview'),
        actions: [
          if (!controller.isEmpty)
            TextButton.icon(
              onPressed: controller.isFull ? null : () => _openPicker(context),
              icon: const Icon(Icons.add),
              label: const Text('Add a match'),
            ),
        ],
      ),
      body: Focus(
        child: controller.isEmpty
            ? const _LiveMatchPicker(isRoute: false)
            : Padding(
                padding: const EdgeInsets.all(10),
                child: _buildGrid(context, ref, controller),
              ),
      ),
    );
  }

  void _openPicker(BuildContext context) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const _AddMatchScreen()));
  }

  Widget _buildGrid(
    BuildContext context,
    WidgetRef ref,
    MultiviewController controller,
  ) {
    final panes = controller.panes;

    Widget paneAt(int index) => _PaneTile(
      // Keyed by pane id: removing an early pane must not shift later
      // panes' state (and live backends) into the wrong slots.
      key: ValueKey(panes[index].id),
      autofocus: index == 0,
      pane: panes[index],
      isActive: controller.activeIndex == index,
      onActivate: () => controller.setActive(index),
      onRemove: () => controller.remove(index),
      onOpenPlayer: () => _openPanePlayer(context, ref, index),
      onChangeSource: () => _openSourceSheet(context, ref, index),
    );

    if (panes.length == 1) return paneAt(0);
    if (panes.length == 2) {
      // Half and half, side by side.
      return Row(
        children: [
          Expanded(child: paneAt(0)),
          const SizedBox(width: 8),
          Expanded(child: paneAt(1)),
        ],
      );
    }
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 16 / 9,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: panes.length,
      itemBuilder: (context, index) => paneAt(index),
    );
  }

  /// Lets the user swap one pane's source without leaving Multiview: the
  /// sheet lists the match's resolved sources and [MultiviewController.replace]
  /// swaps the pane to the chosen one (its tile reopens on the new source).
  Future<void> _openSourceSheet(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) async {
    final controller = ref.read(multiviewProvider);
    if (index < 0 || index >= controller.panes.length) return;
    final pane = controller.panes[index];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _PaneSourceSheet(
        eventId: pane.event.id,
        currentSource: pane.source,
        onSelect: (chosen) {
          Navigator.of(sheetContext).pop();
          controller.replace(index, pane.event, chosen);
        },
      ),
    );
  }

  /// Opens the tapped match in the fullscreen player at the pane's current
  /// source. Pane audio is suspended while the player is open (so only one
  /// stream is ever audible) and restored to this pane on return.
  Future<void> _openPanePlayer(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) async {
    final controller = ref.read(multiviewProvider);
    if (index < 0 || index >= controller.panes.length) return;
    final pane = controller.panes[index];
    controller.clearActive();

    List<StreamSource> streams;
    try {
      streams = await ref.read(resolvedStreamsProvider(pane.event.id).future);
    } catch (_) {
      streams = const <StreamSource>[];
    }
    if (!context.mounted) return;
    final initialStreams = streams.isEmpty
        ? <StreamSource>[pane.source]
        : streams;
    var initialIndex = initialStreams.indexWhere(
      (s) =>
          s.id == pane.source.id ||
          (s.url.isNotEmpty && s.url == pane.source.url),
    );
    if (initialIndex < 0) initialIndex = 0;

    await context.push(
      '/player',
      extra: PlayerRouteArgs(
        event: pane.event,
        streams: initialStreams,
        initialIndex: initialIndex,
      ),
    );
    if (!context.mounted) return;
    final current = ref.read(multiviewProvider);
    final restored = current.panes.indexWhere((p) => p.id == pane.id);
    if (restored >= 0) {
      current.setActive(restored);
    } else if (current.panes.isNotEmpty) {
      current.setActive(0);
    }
  }
}

/// Full-screen live-match picker pushed by the "Add a match" button.
class _AddMatchScreen extends StatelessWidget {
  const _AddMatchScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.pop(),
        ),
        title: const Text('Add a match'),
      ),
      body: const Focus(child: _LiveMatchPicker(isRoute: true)),
    );
  }
}

/// Home-style card grid restricted to live matches. Tapping a card adds the
/// match's best playable source as a pane.
class _LiveMatchPicker extends ConsumerWidget {
  const _LiveMatchPicker({required this.isRoute});

  final bool isRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncEvents = ref.watch(eventsProvider);
    final controller = ref.watch(multiviewProvider);
    final theme = Theme.of(context);

    return asyncEvents.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load matches',
        message: error.toString(),
      ),
      data: (events) {
        final live = events.where((event) => event.isLive).toList();
        if (live.isEmpty) {
          return const EmptyState(
            icon: Icons.live_tv_outlined,
            title: 'No live matches right now',
            message: 'Matches appear here as soon as they kick off.',
          );
        }
        final addedIds = controller.panes.map((p) => p.event.id).toSet();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
              child: Text(
                'LIVE NOW — TAP A MATCH TO ADD IT',
                style: theme.textTheme.labelLarge?.copyWith(
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Same responsive columns as the Home grid.
                  final columns = constraints.maxWidth >= 1000
                      ? 4
                      : (constraints.maxWidth >= 640 ? 3 : 2);
                  return GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      childAspectRatio: 1.5,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                    ),
                    itemCount: live.length,
                    itemBuilder: (context, index) {
                      final event = live[index];
                      return EventCard(
                        event: event,
                        width: double.infinity,
                        compact: true,
                        autofocus: index == 0,
                        onTap: () => _pick(
                          context,
                          ref,
                          event,
                          alreadyAdded: addedIds.contains(event.id),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    SportEvent event, {
    required bool alreadyAdded,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    if (alreadyAdded) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Already in Multiview')),
      );
      return;
    }
    final controller = ref.read(multiviewProvider);
    if (controller.isFull) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Multiview is full')),
      );
      return;
    }
    final resolved = await ref.read(streamResolverProvider).resolve(event);
    final ranked = EventAggregationService.rankStreams(resolved);
    // Panes play through the same Better Player backend as the fullscreen
    // player, so ClearKey DASH sources are playable here too.
    final playable = ranked.where(
      (stream) =>
          stream.canPlayOn(supportsWebView: PlatformDetector.supportsWebView),
    );
    if (!context.mounted) return;
    if (playable.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No playable source for this event')),
      );
      return;
    }
    // Prefer an already-resolved direct source over an embed placeholder
    // (the pane re-resolves embeds on open, but a direct URL just plays).
    final playableList = playable.toList();
    final chosen = playableList.firstWhere(
      (stream) => !stream.isEmbed && stream.url.startsWith('http'),
      orElse: () => playableList.first,
    );
    final added = controller.add(event, chosen);
    if (!context.mounted) return;
    if (isRoute) Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(added ? 'Added to Multiview' : 'Multiview is full'),
      ),
    );
  }
}

/// Source list for one pane: every resolved source for the match, with the
/// pane's current source checked.
class _PaneSourceSheet extends ConsumerWidget {
  const _PaneSourceSheet({
    required this.eventId,
    required this.currentSource,
    required this.onSelect,
  });

  final String eventId;
  final StreamSource currentSource;
  final ValueChanged<StreamSource> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncStreams = ref.watch(resolvedStreamsProvider(eventId));
    final theme = Theme.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'CHANGE SOURCE',
                style: theme.textTheme.labelLarge?.copyWith(
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          Flexible(
            child: asyncStreams.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, __) =>
                  const ListTile(title: Text('No sources available')),
              data: (streams) {
                if (streams.isEmpty) {
                  return const ListTile(title: Text('No sources available'));
                }
                return ListView.builder(
                  shrinkWrap: true,
                  itemCount: streams.length,
                  itemBuilder: (context, index) {
                    final source = streams[index];
                    final isCurrent =
                        source.id == currentSource.id ||
                        (source.url.isNotEmpty &&
                            source.url == currentSource.url);
                    return ListTile(
                      leading: Icon(
                        source.kind == StreamKind.dash
                            ? Icons.shield_outlined
                            : Icons.source_outlined,
                      ),
                      title: Text(source.name),
                      subtitle: Text(
                        [
                          source.providerId,
                          source.kind.label,
                          source.quality.label,
                        ].join(' · '),
                      ),
                      trailing: isCurrent ? const Icon(Icons.check) : null,
                      onTap: () => onSelect(source),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PaneTile extends ConsumerStatefulWidget {
  const _PaneTile({
    required this.pane,
    required this.isActive,
    required this.onActivate,
    required this.onRemove,
    required this.onOpenPlayer,
    required this.onChangeSource,
    this.autofocus = false,
    super.key,
  });

  final MultiviewPane pane;

  /// Requests focus on mount (first pane in the grid).
  final bool autofocus;
  final bool isActive;
  final VoidCallback onActivate;
  final VoidCallback onRemove;

  /// Tapping the pane opens the match in the fullscreen player.
  final VoidCallback onOpenPlayer;

  /// The source button (and long-press) swaps this pane's source in place.
  final VoidCallback onChangeSource;

  @override
  ConsumerState<_PaneTile> createState() => _PaneTileState();
}

class _PaneTileState extends ConsumerState<_PaneTile> {
  PlaybackBackend? _backend;
  StreamSubscription<PlaybackEvent>? _backendEvents;
  Timer? _watchdog;
  Duration? _lastPosition;
  int _stallChecks = 0;
  int _reopenAttempts = 0;
  bool _initialising = true;
  bool _failed = false;
  int _openSeq = 0;
  Widget? _cachedView;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(covariant _PaneTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pane.id != oldWidget.pane.id) {
      _reopenAttempts = 0;
      _open();
    } else if (widget.isActive != oldWidget.isActive) {
      _backend?.setVolume(widget.isActive ? 1 : 0);
    }
  }

  @override
  void dispose() {
    _openSeq++;
    _watchdog?.cancel();
    _watchdog = null;
    _backendEvents?.cancel();
    _backendEvents = null;
    _backend?.dispose();
    _backend = null;
    // Panes keep the screen awake together; releasing per-pane is safe
    // (wakelock_plus is a plain enable/disable flag, and any live pane
    // re-enables on its next open/play).
    WakelockPlus.disable().ignore();
    super.dispose();
  }

  /// A pane can stall on a frozen frame (buffering event lost, segment
  /// fetch hung) without ever reporting an error. If the playhead has not
  /// moved for ~30s, reopen the pane with a fresh resolution — capped so a
  /// permanently dead feed does not reopen-loop forever.
  void _checkStall(int seq) {
    if (!mounted || seq != _openSeq || _failed) return;
    final backend = _backend;
    if (backend == null || !backend.isInitialized) return;
    final position = backend.position;
    if (_lastPosition != null && position > _lastPosition!) {
      _lastPosition = position;
      _stallChecks = 0;
      _reopenAttempts = 0;
      return;
    }
    _lastPosition = position;
    _stallChecks++;
    if (_stallChecks >= 6) {
      _stallChecks = 0;
      if (_reopenAttempts < 3) {
        _reopenAttempts++;
        unawaited(_open());
      }
    }
  }

  Future<void> _open() async {
    final seq = ++_openSeq;
    _watchdog?.cancel();
    _watchdog = null;
    _lastPosition = null;
    _stallChecks = 0;
    _backendEvents?.cancel();
    _backendEvents = null;
    _backend?.dispose();
    _backend = null;
    _cachedView = null;
    _failed = false;
    if (!mounted) return;

    // Panes must go through the same pipeline as the fullscreen player:
    // a fresh resolve attempt for embed placeholders/stale tokens, then the
    // local relay for token-bound hosts, then the Better Player backend
    // (which also runs ClearKey sessions). Handing the picked URL straight
    // to a player fails for embeds, extensionless token playlists, DamiTV
    // signed feeds and ClearKey DASH.
    var source = widget.pane.source;
    try {
      source = await ref
          .read(streamResolverProvider)
          .resolveAtPlay(widget.pane.event, source)
          .timeout(const Duration(seconds: 22));
    } catch (_) {
      // Keep the picked source; the embed/dash checks below fail the pane
      // gracefully instead of crashing it.
    }
    if (seq != _openSeq || !mounted) return;
    if (source.isEmbed || !source.hasUrl) {
      setState(() => _initialising = false);
      return;
    }
    final needsRelay = source.url.contains('chatgpt.hereisman.net');
    if (needsRelay &&
        source.url.startsWith('http') &&
        !source.url.contains('127.0.0.1')) {
      try {
        final wrapped = await DamiTvProxy.instance.wrap(
          source.url,
          headers: source.headers,
        );
        source = source.copyWith(url: wrapped);
      } catch (_) {}
      if (seq != _openSeq || !mounted) return;
    }

    final backend = const DefaultPlaybackBackendFactory().create();
    _backend = backend;
    _backendEvents = backend.events.listen((event) {
      if (event.kind == PlaybackEventKind.error && mounted && seq == _openSeq) {
        setState(() => _failed = true);
      }
    });
    try {
      await backend.open(
        source.url,
        headers: source.headers,
        clearKeyJson: source.hasClearKey
            ? clearKeyJsonFromLicense(source.drmLicense)
            : null,
      );
      if (seq != _openSeq || !mounted) {
        backend.dispose();
        return;
      }
      // Every pane must keep playing simultaneously: without this, each
      // ExoPlayer takes audio focus on play() and pauses the others, so
      // panes freeze in alternation. Audibility is governed by volume
      // (active pane only), not focus.
      backend.setMixWithOthers(true);
      await backend.setVolume(widget.isActive ? 1 : 0);
      await backend.play();
      if (seq != _openSeq || !mounted) return;
      // Keep the TV awake while panes are playing (see VideoPlayerScreen).
      WakelockPlus.enable().ignore();
    } catch (_) {
      // The pane shows the error fallback; other panes keep playing.
      if (seq == _openSeq && mounted) _failed = true;
    }
    if (seq == _openSeq && mounted && !_failed) {
      _watchdog = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _checkStall(seq),
      );
    }
    if (mounted) setState(() => _initialising = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backend = _backend;
    final ready = backend != null && backend.isInitialized && !_failed;
    final title = widget.pane.event.title;

    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (focused) widget.onActivate();
      },
      // GestureDetector taps don't fire from ENTER on a focused pane, so
      // activate the player explicitly (same as tapping the pane).
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          widget.onOpenPlayer();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onOpenPlayer,
        onLongPress: widget.onChangeSource,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.isActive
                  ? theme.colorScheme.onSurface
                  : theme.dividerColor,
              width: widget.isActive ? 3 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              if (ready)
                SizedBox.expand(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: 320,
                      height: 180,
                      child: _cachedView ??= backend.buildView(),
                    ),
                  ),
                )
              else if (_initialising)
                const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                )
              else
                const Center(
                  child: Icon(Icons.error_outline, color: Colors.white54),
                ),
              Positioned(
                left: 8,
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  color: Colors.black54,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 6,
                bottom: 6,
                child: _PaneCornerButton(
                  icon: Icons.source_outlined,
                  tooltip: 'Change source',
                  onPressed: widget.onChangeSource,
                ),
              ),
              Positioned(
                right: 6,
                bottom: 6,
                child: _PaneCornerButton(
                  icon: Icons.close,
                  onPressed: widget.onRemove,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Panes' corner buttons on live video: when remote-focused they invert
/// to a white disc with a black icon, so button focus is unmistakable
/// and distinguishable from the pane's own active border.
class _PaneCornerButton extends StatefulWidget {
  const _PaneCornerButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  State<_PaneCornerButton> createState() => _PaneCornerButtonState();
}

class _PaneCornerButtonState extends State<_PaneCornerButton> {
  final FocusNode _node = FocusNode(debugLabel: 'pane-corner');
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
    return Focus(
      onFocusChange: _handleFocus,
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _focused ? Colors.white : Colors.transparent,
        ),
        child: IconButton(
          focusNode: _node,
          tooltip: widget.tooltip,
          focusColor: Colors.white38,
          icon: Icon(
            widget.icon,
            color: _focused ? Colors.black : Colors.white,
            size: 18,
          ),
          onPressed: widget.onPressed,
        ),
      ),
    );
  }
}
