import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/network/dami_tv_proxy.dart';
import '../../core/platform/platform_detector.dart';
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
/// them share the screen. On TV, a deterministic D-pad lattice walks the
/// pane surfaces and their three corner buttons (source, audio, close).
/// Only one pane is audible at a time — set explicitly via its audio button.
class MultiviewScreen extends ConsumerStatefulWidget {
  const MultiviewScreen({super.key});

  @override
  ConsumerState<MultiviewScreen> createState() => _MultiviewScreenState();
}

class _MultiviewScreenState extends ConsumerState<MultiviewScreen> {
  final _gridKey = GlobalKey<_MultiviewGridState>();

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(multiviewProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        child: controller.isEmpty
            ? Column(
                children: [
                  _mvTopBar(
                    context: context,
                    onBack: () => context.pop(),
                    canAdd: false,
                    onAdd: null,
                    backNode: null,
                    addNode: null,
                  ),
                  const Expanded(child: _LiveMatchPicker(isRoute: false)),
                ],
              )
            : _MultiviewGrid(
                key: _gridKey,
                onBack: () => context.pop(),
                onAdd: () => _openPicker(context),
                onRemove: (index) => ref.read(multiviewProvider).remove(index),
                // Exactly one pane is audible at all times. Pressing the
                // already-audible pane's button is a no-op rather than
                // muting every pane (which left Multiview silently playing).
                onToggleAudio: (index) =>
                    ref.read(multiviewProvider).setActive(index),
                onChangeSource: (index) =>
                    _openSourceSheet(context, ref, index),
              ),
      ),
    );
  }

  Widget _mvTopBar({
    required BuildContext context,
    required VoidCallback onBack,
    required VoidCallback? onAdd,
    required FocusNode? backNode,
    required FocusNode? addNode,
    required bool canAdd,
  }) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 68,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                _TopButton(
                  focusNode: backNode,
                  icon: Icons.arrow_back,
                  tooltip: 'Back',
                  onPressed: onBack,
                  debugLabel: 'mv-top-back',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Multiview',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (canAdd && onAdd != null)
                  _TopButton(
                    focusNode: addNode,
                    icon: Icons.add,
                    tooltip: 'Add a match',
                    onPressed: onAdd,
                    debugLabel: 'mv-top-add',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openPicker(BuildContext context) {
    _gridKey.currentState?.pauseUiTimer();
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const _AddMatchScreen()))
        .whenComplete(() {
          _gridKey.currentState?.resumeUiTimer();
          _gridKey.currentState?.refocusGrid();
        });
  }

  /// Source picker bar: swaps one pane's source without leaving Multiview.
  Future<void> _openSourceSheet(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) async {
    final controller = ref.read(multiviewProvider);
    if (index < 0 || index >= controller.panes.length) return;
    final pane = controller.panes[index];
    _gridKey.currentState?.pauseUiTimer();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      constraints: const BoxConstraints(maxHeight: 320),
      builder: (sheetContext) => _PaneSourceSheet(
        eventId: pane.event.id,
        currentSource: pane.source,
        onSelect: (chosen) {
          Navigator.of(sheetContext).pop();
          controller.replace(index, pane.event, chosen);
        },
      ),
    );
    _gridKey.currentState?.resumeUiTimer();
    _gridKey.currentState?.refocusGrid();
  }
}

enum _MvTargetKind { top, pane, button }

class _MvTarget {
  const _MvTarget(this.kind, this.index, this.slot);

  final _MvTargetKind kind;

  /// Top-button index or pane index.
  final int index;

  /// -1 for a pane surface; 0=source, 1=audio, 2=close for a pane button.
  final int slot;
}

/// Deterministic TV grid: own top-bar nodes, pane surface nodes, and three
/// button nodes per pane. D-pad movement uses grid coordinates instead of
/// Flutter's geometric traversal, which dropped RIGHT presses and could never
/// reach corner buttons. Pane chrome fades after 5s of no remote activity.
class _MultiviewGrid extends ConsumerStatefulWidget {
  const _MultiviewGrid({
    required this.onBack,
    required this.onAdd,
    required this.onRemove,
    required this.onToggleAudio,
    required this.onChangeSource,
    super.key,
  });

  final VoidCallback onBack;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final void Function(int index) onToggleAudio;
  final void Function(int index) onChangeSource;

  @override
  ConsumerState<_MultiviewGrid> createState() => _MultiviewGridState();
}

class _MultiviewGridState extends ConsumerState<_MultiviewGrid> {
  static const _uiHideDelay = Duration(seconds: 5);

  final FocusNode _gridNode = FocusNode(debugLabel: 'mv-grid');
  final FocusNode _backNode = FocusNode(debugLabel: 'mv-top-back');
  final FocusNode _addNode = FocusNode(debugLabel: 'mv-top-add');
  final List<FocusNode> _paneNodes = <FocusNode>[];
  final List<List<FocusNode>> _buttonNodes = <List<FocusNode>>[];

  bool _uiVisible = true;
  bool _timerPaused = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _armUiTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => refocusGrid());
  }

  /// Keeps primary focus on a registered node in the grid after modal routes
  /// (picker, source bar) and SnackBars come and go. Without this, key events
  /// can be routed to an unrelated FocusScope and never reach [_handleKey].
  void refocusGrid() {
    if (!mounted) return;
    _focus(const _MvTarget(_MvTargetKind.top, 0, -1));
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _gridNode.dispose();
    _backNode.dispose();
    _addNode.dispose();
    for (final node in _paneNodes) {
      node.dispose();
    }
    for (final row in _buttonNodes) {
      for (final node in row) {
        node.dispose();
      }
    }
    super.dispose();
  }

  void _armUiTimer() {
    _hideTimer?.cancel();
    if (_timerPaused) return;
    _hideTimer = Timer(_uiHideDelay, _autoHideUi);
  }

  void _revealUi() {
    if (!mounted) return;
    if (!_uiVisible) setState(() => _uiVisible = true);
    _armUiTimer();
  }

  void _autoHideUi() {
    if (!mounted || !_uiVisible || _timerPaused) return;
    // Move focus off a button onto its pane surface so buttons are not left
    // focused while invisible — the next remote press re-shows everything.
    final primary = FocusManager.instance.primaryFocus;
    final target = _targetOf(primary);
    if (target != null &&
        target.kind == _MvTargetKind.button &&
        target.index < _paneNodes.length &&
        target.index < ref.read(multiviewProvider).panes.length) {
      _paneNodes[target.index].requestFocus();
    }
    setState(() => _uiVisible = false);
  }

  void pauseUiTimer() {
    _timerPaused = true;
    _hideTimer?.cancel();
    if (mounted && !_uiVisible) setState(() => _uiVisible = true);
  }

  void resumeUiTimer() {
    _timerPaused = false;
    _armUiTimer();
  }

  int get _columns => ref.read(multiviewProvider).panes.length == 1 ? 1 : 2;

  (int, int) _coord(int index) => (index ~/ _columns, index % _columns);

  int? _paneAt(int row, int col) {
    final count = ref.read(multiviewProvider).panes.length;
    if (row < 0 || col < 0 || col >= _columns) return null;
    final index = row * _columns + col;
    return index < count ? index : null;
  }

  void _syncNodes(int count) {
    while (_paneNodes.length < count) {
      _paneNodes.add(FocusNode(debugLabel: 'mv-pane-${_paneNodes.length}'));
    }
    while (_buttonNodes.length < count) {
      final paneIndex = _buttonNodes.length;
      _buttonNodes.add([
        FocusNode(debugLabel: 'mv-btn-$paneIndex-source'),
        FocusNode(debugLabel: 'mv-btn-$paneIndex-audio'),
        FocusNode(debugLabel: 'mv-btn-$paneIndex-close'),
      ]);
    }
  }

  _MvTarget? _targetOf(FocusNode? node) {
    if (node == null) return null;
    for (final candidate in <FocusNode>[node, ...node.ancestors]) {
      if (candidate == _backNode) {
        return const _MvTarget(_MvTargetKind.top, 0, -1);
      }
      if (candidate == _addNode) {
        return const _MvTarget(_MvTargetKind.top, 1, -1);
      }
      final paneIndex = _paneNodes.indexOf(candidate);
      if (paneIndex >= 0) {
        return _MvTarget(_MvTargetKind.pane, paneIndex, -1);
      }
      for (var p = 0; p < _buttonNodes.length; p++) {
        final slot = _buttonNodes[p].indexOf(candidate);
        if (slot >= 0) return _MvTarget(_MvTargetKind.button, p, slot);
      }
    }
    return null;
  }

  void _focus(_MvTarget target) {
    switch (target.kind) {
      case _MvTargetKind.top:
        (target.index == 0 ? _backNode : _addNode).requestFocus();
      case _MvTargetKind.pane:
        _paneNodes[target.index].requestFocus();
      case _MvTargetKind.button:
        _buttonNodes[target.index][target.slot].requestFocus();
    }
  }

  /// Deterministic lattice navigation. From a pane surface LEFT/RIGHT/UP/DOWN
  /// move to the adjacent match; from a button, LEFT/RIGHT walk its row and
  /// cross pane edges, UP/DOWN cross rows at the same button slot.
  _MvTarget? _move(_MvTarget from, LogicalKeyboardKey key) {
    final count = ref.read(multiviewProvider).panes.length;
    final left = key == LogicalKeyboardKey.arrowLeft;
    final right = key == LogicalKeyboardKey.arrowRight;
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    if (!left && !right && !up && !down) return null;

    if (from.kind == _MvTargetKind.top) {
      if (left) return const _MvTarget(_MvTargetKind.top, 0, -1);
      if (right) return const _MvTarget(_MvTargetKind.top, 1, -1);
      if (down && count > 0) return const _MvTarget(_MvTargetKind.pane, 0, -1);
      return from;
    }

    final (row, col) = _coord(from.index);

    if (from.kind == _MvTargetKind.pane) {
      if (left) {
        final target = _paneAt(row, col - 1);
        if (target != null) return _MvTarget(_MvTargetKind.pane, target, -1);
        return from;
      }
      if (right) {
        final target = _paneAt(row, col + 1);
        if (target != null) return _MvTarget(_MvTargetKind.pane, target, -1);
        return from;
      }
      if (up) {
        var r = row - 1;
        while (r >= 0) {
          final target = _paneAt(r, col) ?? _paneAt(r, _columns - 1);
          if (target != null) return _MvTarget(_MvTargetKind.pane, target, -1);
          r--;
        }
        return const _MvTarget(_MvTargetKind.top, 0, -1);
      }
      if (down) {
        var r = row + 1;
        while (r < (count / _columns).ceil()) {
          final target = _paneAt(r, col) ?? _paneAt(r, 0);
          if (target != null) return _MvTarget(_MvTargetKind.pane, target, -1);
          r++;
        }
        // Bottom row: DOWN drops into this pane's button row.
        return _MvTarget(_MvTargetKind.button, from.index, 0);
      }
      return from;
    }

    // Button target: slot 0=source, 1=audio, 2=close.
    final slot = from.slot;
    if (left) {
      if (slot > 0) {
        return _MvTarget(_MvTargetKind.button, from.index, slot - 1);
      }
      final neighbour = _paneAt(row, col - 1);
      if (neighbour != null) {
        return _MvTarget(_MvTargetKind.button, neighbour, 2);
      }
      return from;
    }
    if (right) {
      if (slot < 2) {
        return _MvTarget(_MvTargetKind.button, from.index, slot + 1);
      }
      final neighbour = _paneAt(row, col + 1);
      if (neighbour != null) {
        return _MvTarget(_MvTargetKind.button, neighbour, 0);
      }
      return from;
    }
    if (up) {
      if (row == 0) return _MvTarget(_MvTargetKind.pane, from.index, -1);
      var r = row - 1;
      while (r >= 0) {
        final target = _paneAt(r, col) ?? _paneAt(r, _columns - 1);
        if (target != null) {
          return _MvTarget(_MvTargetKind.button, target, slot);
        }
        r--;
      }
      return _MvTarget(_MvTargetKind.pane, from.index, -1);
    }
    if (down) {
      var r = row + 1;
      while (r < (count / _columns).ceil()) {
        final target = _paneAt(r, col) ?? _paneAt(r, 0);
        if (target != null) {
          return _MvTarget(_MvTargetKind.button, target, slot);
        }
        r++;
      }
      return from;
    }
    return from;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Any remote button brings back the faded pane chrome and re-arms 5s.
    _revealUi();
    final primary = FocusManager.instance.primaryFocus;
    final target = _targetOf(primary);
    if (target == null) {
      // Focus can land on an unregistered node (e.g. when the picker route
      // pops or a SnackBar takes focus). Reclaim it immediately instead of
      // letting Flutter's geometric traversal pick an arbitrary control.
      final count = ref.read(multiviewProvider).panes.length;
      if (count > 0) {
        _focus(
          event.logicalKey == LogicalKeyboardKey.arrowUp
              ? const _MvTarget(_MvTargetKind.top, 0, -1)
              : const _MvTarget(_MvTargetKind.pane, 0, -1),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final next = _move(target, event.logicalKey);
    if (next == null) return KeyEventResult.ignored;
    _focus(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(multiviewProvider);
    final panes = controller.panes;
    _syncNodes(panes.length);
    return Focus(
      focusNode: _gridNode,
      onKeyEvent: _handleKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: _buildPaneGrid(panes, controller),
            ),
          ),
          _buildOverlayControls(controller),
        ],
      ),
    );
  }

  /// Transparent pill buttons float over the streams instead of reserving a
  /// separate top bar, so every pixel of the screen belongs to the feeds.
  /// They fade with the rest of the pane chrome after 5s idle.
  Widget _buildOverlayControls(MultiviewController controller) {
    return Positioned.fill(
      child: AnimatedOpacity(
        opacity: _uiVisible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: IgnorePointer(
          ignoring: !_uiVisible,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _TopButton(
                    focusNode: _backNode,
                    icon: Icons.arrow_back,
                    label: 'Back',
                    tooltip: 'Back',
                    onPressed: widget.onBack,
                    debugLabel: 'mv-top-back',
                    pill: true,
                  ),
                  const Spacer(),
                  if (!controller.isFull)
                    _TopButton(
                      focusNode: _addNode,
                      icon: Icons.add,
                      tooltip: 'Add a match',
                      onPressed: widget.onAdd,
                      debugLabel: 'mv-top-add',
                      pill: true,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _paneTile(int index, MultiviewController controller) {
    final pane = controller.panes[index];
    return _PaneTile(
      key: ValueKey(pane.id),
      pane: pane,
      paneNode: _paneNodes[index],
      buttonNodes: _buttonNodes[index],
      isAudible: controller.activeIndex == index,
      showUi: _uiVisible,
      onKeyActivity: _revealUi,
      onRemove: () => widget.onRemove(index),
      onChangeSource: () => widget.onChangeSource(index),
      onToggleAudio: () => widget.onToggleAudio(index),
    );
  }

  Widget _buildPaneGrid(
    List<MultiviewPane> panes,
    MultiviewController controller,
  ) {
    // Every pane takes the full available cell; each feed is fitted inside it
    // with BoxFit.contain at its *actual* aspect ratio, so streams are as
    // large as the screen allows without stretching or cropping scoreboards.
    final columns = _columns;
    final rows = <Widget>[];
    for (var row = 0; row < (panes.length / columns).ceil(); row++) {
      final rowPanes = <Widget>[];
      for (var col = 0; col < columns; col++) {
        final index = row * columns + col;
        if (index >= panes.length) continue;
        if (col > 0) rowPanes.add(const SizedBox(width: 6));
        rowPanes.add(Expanded(child: _paneTile(index, controller)));
      }
      if (row > 0) rows.add(const SizedBox(height: 6));
      rows.add(
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rowPanes,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

class _TopButton extends StatefulWidget {
  const _TopButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.debugLabel,
    this.focusNode,
    this.label,
    this.pill = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final String debugLabel;
  final FocusNode? focusNode;
  final String? label;
  final bool pill;

  @override
  State<_TopButton> createState() => _TopButtonState();
}

class _TopButtonState extends State<_TopButton> {
  final FocusNode _internalNode = FocusNode();
  bool _focused = false;

  FocusNode get _node => widget.focusNode ?? _internalNode;

  @override
  void dispose() {
    _internalNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _node,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        label: widget.tooltip,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: widget.pill ? null : 44,
            height: widget.pill ? 40 : 44,
            padding: widget.pill && widget.label != null
                ? const EdgeInsets.symmetric(horizontal: 14)
                : widget.pill
                ? const EdgeInsets.symmetric(horizontal: 10)
                : EdgeInsets.zero,
            alignment: Alignment.center,
            decoration: widget.pill
                ? BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: _focused ? 1 : 0.75,
                      ),
                      width: _focused ? 2 : 1.5,
                    ),
                    boxShadow: const [
                      BoxShadow(color: Color(0x66000000), blurRadius: 6),
                    ],
                  )
                : BoxDecoration(
                    color: _focused
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: _focused
                        ? Border.all(color: Colors.white, width: 2)
                        : null,
                  ),
            child: Tooltip(
              message: widget.tooltip,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(widget.icon, color: Colors.white, size: 20),
                  if (widget.label != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      widget.label!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen live-match picker pushed by the "Add a match" button.
class _AddMatchScreen extends StatelessWidget {
  const _AddMatchScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: Focus(
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.enter ||
                    event.logicalKey == LogicalKeyboardKey.select ||
                    event.logicalKey == LogicalKeyboardKey.space)) {
              context.pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back',
            onPressed: () => context.pop(),
          ),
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
                      mainAxisExtent: EventCard.gridExtent,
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
                    return Focus(
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent &&
                            (event.logicalKey == LogicalKeyboardKey.enter ||
                                event.logicalKey == LogicalKeyboardKey.select ||
                                event.logicalKey == LogicalKeyboardKey.space)) {
                          onSelect(source);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: ListTile(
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
                      ),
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
    required this.paneNode,
    required this.buttonNodes,
    required this.isAudible,
    required this.showUi,
    required this.onKeyActivity,
    required this.onRemove,
    required this.onChangeSource,
    required this.onToggleAudio,
    super.key,
  });

  final MultiviewPane pane;
  final FocusNode paneNode;
  final List<FocusNode> buttonNodes;

  /// True only when this pane currently owns the audio (white outline).
  final bool isAudible;

  /// False when the 5s idle timer faded out all pane chrome.
  final bool showUi;
  final VoidCallback onKeyActivity;
  final VoidCallback onRemove;
  final VoidCallback onChangeSource;
  final VoidCallback onToggleAudio;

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
  int _sourceIndex = 0;
  List<StreamSource> _candidates = <StreamSource>[];
  StreamSource? _activeSource;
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
    } else if (widget.isAudible != oldWidget.isAudible) {
      _backend?.setVolume(widget.isAudible ? 1 : 0);
    }
  }

  @override
  void dispose() {
    _openSeq++;
    _errorReopenTimer?.cancel();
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

  Timer? _errorReopenTimer;

  /// Ordered fallback sources for this pane: picked source first, then other
  /// resolved playable sources for the same match. Live HLS feeds frequently
  /// drift (BehindLiveWindowException) or expire mid-game; a single dead
  /// server must not leave a pane stuck on an error icon.
  Future<List<StreamSource>> _loadCandidates() async {
    const limit = 6;
    final list = <StreamSource>[widget.pane.source];
    try {
      final resolved = await ref
          .read(resolvedStreamsProvider(widget.pane.event.id).future)
          .timeout(const Duration(seconds: 15));
      for (final item in resolved) {
        if (list.length >= limit) break;
        if (item.isEmbed || !item.hasUrl || !item.url.startsWith('http')) {
          continue;
        }
        if (list.any((s) => s.id == item.id || s.url == item.url)) continue;
        list.add(item);
      }
    } catch (_) {}
    return list;
  }

  /// Live HLS panes can hit BehindLiveWindowException or a transient segment
  /// error. Reopen briefly, then advance to the next source before giving up.
  void _handleFailure(int seq) {
    if (!mounted || seq != _openSeq) return;
    _errorReopenTimer?.cancel();
    if (_reopenAttempts < 2) {
      _reopenAttempts++;
      setState(() => _initialising = true);
      _errorReopenTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted && seq == _openSeq) unawaited(_open());
      });
    } else if (_sourceIndex + 1 < _candidates.length) {
      _sourceIndex++;
      _reopenAttempts = 0;
      setState(() => _initialising = true);
      _errorReopenTimer = Timer(const Duration(milliseconds: 400), () {
        if (mounted && seq == _openSeq) unawaited(_open());
      });
    } else {
      setState(() {
        _failed = true;
        _initialising = false;
      });
    }
  }

  /// A pane can stall on a frozen frame (buffering event lost, segment
  /// fetch hung) without ever reporting an error. If the playhead has not
  /// moved for ~30s, recover the same way as a playback error.
  void _checkStall(int seq) {
    if (!mounted || seq != _openSeq || _failed) return;
    final backend = _backend;
    if (backend == null || !backend.isInitialized) return;
    // Re-assert the pane's volume on every watchdog tick: an HLS discontinuity
    // or track change can rebuild the AudioTrack at full volume, which would
    // otherwise make two panes audible at once (or leave the active one mute).
    unawaited(backend.setVolume(widget.isAudible ? 1 : 0));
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
      _handleFailure(seq);
    }
  }

  Future<void> _open() async {
    final seq = ++_openSeq;
    _errorReopenTimer?.cancel();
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

    if (_candidates.isEmpty) {
      _candidates = await _loadCandidates();
      if (seq != _openSeq || !mounted) return;
    }
    var source = _candidates[_sourceIndex.clamp(0, _candidates.length - 1)];
    _activeSource = source;

    // Panes go through the same pipeline as the fullscreen player: a fresh
    // resolve attempt, then the local relay for token-bound hosts, then the
    // Better Player backend (which also runs ClearKey sessions).
    try {
      source = await ref
          .read(streamResolverProvider)
          .resolveAtPlay(widget.pane.event, source)
          .timeout(const Duration(seconds: 22));
    } catch (_) {
      // Keep the picked source; the embed/dash checks below fail gracefully.
    }
    if (seq != _openSeq || !mounted) return;
    if (source.isEmbed || !source.hasUrl) {
      _handleFailure(seq);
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
        _handleFailure(seq);
      }
    });
    try {
      await backend.open(
        source.url,
        headers: source.headers,
        clearKeyJson: source.hasClearKey
            ? clearKeyJsonFromLicense(source.drmLicense)
            : null,
        mixWithOthers: true,
        volume: widget.isAudible ? 1 : 0,
      );
      if (seq != _openSeq || !mounted) {
        backend.dispose();
        return;
      }
      // Every pane must keep playing simultaneously: each ExoPlayer takes
      // audio focus on play() and pauses the others without this.
      backend.setMixWithOthers(true);
      await backend.setVolume(widget.isAudible ? 1 : 0);
      await backend.play();
      if (seq != _openSeq || !mounted) return;
      WakelockPlus.enable().ignore();
    } catch (_) {
      if (seq == _openSeq && mounted) _handleFailure(seq);
    }
    if (seq == _openSeq && mounted && !_failed) {
      _watchdog = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _checkStall(seq),
      );
    }
    if (mounted) setState(() => _initialising = false);
  }

  static double _videoAspectRatio(PlaybackBackend? backend) {
    final ratio = backend?.aspectRatio ?? 16 / 9;
    if (!ratio.isFinite || ratio < 0.3 || ratio > 4) return 16 / 9;
    return ratio;
  }

  void _retryFromFirstSource() {
    if (!_failed) return;
    _sourceIndex = 0;
    _reopenAttempts = 0;
    _candidates = <StreamSource>[];
    setState(() {
      _failed = false;
      _initialising = true;
    });
    unawaited(_open());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backend = _backend;
    final ready = backend != null && backend.isInitialized && !_failed;
    final title = widget.pane.event.title;
    final streamName = _activeSource?.name ?? widget.pane.source.name;
    final buttons = widget.buttonNodes;

    return Focus(
      focusNode: widget.paneNode,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        widget.onKeyActivity();
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.space) {
          // CENTER on a pane reveals its buttons; it never opens the player.
          // If every source failed, restart from the primary source.
          _retryFromFirstSource();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SizedBox.expand(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            widget.onKeyActivity();
            _retryFromFirstSource();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: widget.isAudible
                    ? theme.colorScheme.onSurface
                    : theme.dividerColor,
                width: widget.isAudible ? 3 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                if (ready)
                  SizedBox.expand(
                    child: FittedBox(
                      // Fit at the stream's real aspect ratio, never a hard-coded
                      // 16:9 box: the feed fills every available pixel without
                      // stretching or cropping scoreboards.
                      fit: BoxFit.contain,
                      child: SizedBox(
                        width: 320,
                        height: 320 / _videoAspectRatio(backend),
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
                // Match name, stream name, and all three buttons fade together
                // after 5s of no remote activity and return on any button press.
                AnimatedOpacity(
                  opacity: widget.showUi ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  // Never IgnorePointer the whole pane: that would swallow the
                  // tap meant to bring the buttons back. Only the button row
                  // itself is ignored while hidden.
                  child: Stack(
                    children: [
                      Positioned(
                        left: 8,
                        // Clear the floating Back / Add pills at the top edge.
                        top: 56,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          color: Colors.black54,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (streamName.isNotEmpty)
                                Text(
                                  streamName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 10,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 6,
                        bottom: 6,
                        right: 6,
                        child: IgnorePointer(
                          ignoring: !widget.showUi,
                          child: Row(
                            children: [
                              _PaneCornerButton(
                                focusNode: buttons[0],
                                icon: Icons.source_outlined,
                                tooltip: 'Change source',
                                onPressed: widget.onChangeSource,
                                onKeyActivity: widget.onKeyActivity,
                              ),
                              const SizedBox(width: 8),
                              _PaneCornerButton(
                                focusNode: buttons[1],
                                icon: widget.isAudible
                                    ? Icons.volume_up
                                    : Icons.volume_off,
                                tooltip: widget.isAudible
                                    ? 'Mute this match'
                                    : 'Enable audio for this match',
                                highlighted: widget.isAudible,
                                onPressed: widget.onToggleAudio,
                                onKeyActivity: widget.onKeyActivity,
                              ),
                              const Spacer(),
                              _PaneCornerButton(
                                focusNode: buttons[2],
                                icon: Icons.close,
                                tooltip: 'Remove from Multiview',
                                onPressed: widget.onRemove,
                                onKeyActivity: widget.onKeyActivity,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pane buttons on live video. Single focus node with explicit activation, so
/// TV D-pad can land on and press them (no separate InkWell focus node).
/// When focused they invert to a white disc with a black icon.
class _PaneCornerButton extends StatefulWidget {
  const _PaneCornerButton({
    required this.focusNode,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.onKeyActivity,
    this.highlighted = false,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final VoidCallback onKeyActivity;
  final bool highlighted;

  @override
  State<_PaneCornerButton> createState() => _PaneCornerButtonState();
}

class _PaneCornerButtonState extends State<_PaneCornerButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final inverted = _focused || widget.highlighted;
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          widget.onKeyActivity();
          if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.space) {
            widget.onPressed();
            return KeyEventResult.handled;
          }
        }
        // Arrows (and any other remote keys) bubble to the grid's router.
        return KeyEventResult.ignored;
      },
      child: Semantics(
        label: widget.tooltip,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Tooltip(
            message: widget.tooltip,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: inverted
                    ? Colors.white
                    : Colors.black.withValues(alpha: 0.65),
                border: _focused
                    ? Border.all(color: Colors.white, width: 2)
                    : null,
              ),
              child: Icon(
                widget.icon,
                color: inverted ? Colors.black : Colors.white,
                size: 18,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
