import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/platform/platform_detector.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/providers.dart';
import '../../shared/widgets/app_loading_screen.dart';
import '../../shared/widgets/app_logo.dart';

class _Destination {
  const _Destination(this.path, this.label, this.icon, this.selectedIcon);

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const _destinationHome = _Destination(
  '/',
  'Home',
  Icons.home_outlined,
  Icons.home,
);
const _destinationFpl = _Destination(
  '/fpl',
  'FPL',
  Icons.leaderboard_outlined,
  Icons.leaderboard,
);
const _destinationHighlights = _Destination(
  '/highlights',
  'Highlights',
  Icons.video_collection_outlined,
  Icons.video_collection,
);
const _destinationSettings = _Destination(
  '/settings',
  'Settings',
  Icons.settings_outlined,
  Icons.settings,
);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.child, required this.currentPath, super.key});

  final Widget child;
  final String currentPath;

  static int _selectedIndex(List<_Destination> destinations, String path) {
    for (var i = 0; i < destinations.length; i++) {
      final item = destinations[i].path;
      if (item == '/' ? path == '/' : path.startsWith(item)) return i;
    }
    return 0;
  }

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Every time the user comes back into the app, refresh Home matches
    // and Highlights instead of serving whatever was fetched when the
    // process happened to start (TVs often keep apps alive for days).
    if (state == AppLifecycleState.resumed) _refreshAll();
  }

  void _refreshAll() {
    // A fetch already running is by definition fresh — don't pile a
    // second one on top (also absorbs rapid pause/resume flicker).
    if (ref.read(eventsProvider).isLoading) return;
    // Bypass the repository's 45s memory TTL so this is a real refetch,
    // then rebuild the providers on top of the in-flight fetch.
    ref.read(eventRepositoryProvider).fetchAll(force: true).ignore();
    ref.invalidate(eventsProvider);
    ref.invalidate(highlightsProvider);
  }

  @override
  Widget build(BuildContext context) {
    // Cold start with nothing cached yet: show the branded loading screen
    // (crest + spinner) instead of Home's skeleton rows while the first
    // fixture fetch runs. As soon as last-good cached events exist — or
    // the fetch lands/errors — the normal shell takes over.
    // Narrow watches only: rebuild the shell when the values it actually
    // renders change, not on every settings patch or feed emission.
    final eventsLoading = ref.watch(
      eventsProvider.select((events) => events.isLoading),
    );
    final hasCachedEvents = ref.watch(
      cachedEventsProvider.select((events) => events.isNotEmpty),
    );
    if (eventsLoading && !hasCachedEvents) {
      return const AppLoadingScreen();
    }
    final (
      forceTvLayout,
      hasFplLeague,
      highlightsEnabled,
      multiviewEnabled,
    ) = ref.watch(
      settingsProvider.select(
        (settings) => (
          settings.forceTvLayout,
          settings.hasFplLeague,
          settings.highlightsEnabled,
          settings.multiviewEnabled,
        ),
      ),
    );
    final formFactor = PlatformDetector.formFactor(
      context,
      forceTvLayout: forceTvLayout,
    );
    final liveCount = ref.watch(
      liveEventsProvider.select((live) => live.length),
    );

    final destinations = <_Destination>[
      _destinationHome,
      if (hasFplLeague) _destinationFpl,
      if (highlightsEnabled) _destinationHighlights,
      _destinationSettings,
    ];
    final selectedIndex = AppShell._selectedIndex(
      destinations,
      widget.currentPath,
    );

    if (formFactor == TargetFormFactor.tv) {
      return _TvShell(
        destinations: destinations,
        selectedIndex: selectedIndex,
        liveCount: liveCount,
        showMultiviewButton: multiviewEnabled,
        child: widget.child,
      );
    }
    return _MobileShell(
      destinations: destinations,
      selectedIndex: selectedIndex,
      liveCount: liveCount,
      showMultiviewButton: multiviewEnabled,
      child: widget.child,
    );
  }
}

class _TvShell extends StatefulWidget {
  const _TvShell({
    required this.child,
    required this.destinations,
    required this.selectedIndex,
    required this.liveCount,
    required this.showMultiviewButton,
  });

  final Widget child;
  final List<_Destination> destinations;
  final int selectedIndex;
  final int liveCount;
  final bool showMultiviewButton;

  @override
  State<_TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<_TvShell> {
  /// Icon-only until focus enters the rail, like other TV streaming apps.
  bool _expanded = false;
  int _sidebarFocusCount = 0;

  final List<FocusNode> _navNodes = <FocusNode>[];
  final FocusNode _multiviewNode = FocusNode();
  final FocusNode _contentNode = FocusNode(debugLabel: 'shell-content');

  @override
  void dispose() {
    for (final node in _navNodes) {
      node.dispose();
    }
    _navNodes.clear();
    _multiviewNode.dispose();
    _contentNode.dispose();
    super.dispose();
  }

  /// Index of the rail item [node] belongs to (the Multiview button counts
  /// as one past the last destination), or null when focus is elsewhere.
  /// Matches ancestors as well as the node itself: after directional
  /// traversal the primary focus is usually a NavItem's inner InkWell
  /// node, not the outer node in [_navNodes] — identity checks against
  /// the outer nodes alone silently miss it.
  int? _railIndexOf(FocusNode? node) {
    if (node == null) return null;
    for (final candidate in <FocusNode>[node, ...node.ancestors]) {
      if (candidate == _multiviewNode) return widget.destinations.length;
      final index = _navNodes.indexOf(candidate);
      if (index >= 0) return index;
    }
    return null;
  }

  bool _isInContent(FocusNode? node) {
    if (node == null) return false;
    if (node == _contentNode) return true;
    return node.ancestors.contains(_contentNode);
  }

  /// Rail order: destinations top-to-bottom, then the Multiview button.
  int get _railMaxIndex =>
      widget.destinations.length - 1 + (widget.showMultiviewButton ? 1 : 0);

  void _focusRail(int index) {
    if (!_expanded) setState(() => _expanded = true);
    if (index < _navNodes.length) {
      _navNodes[index].requestFocus();
    } else if (widget.showMultiviewButton) {
      _multiviewNode.requestFocus();
    }
  }

  void _activateRail(int index) {
    if (index < widget.destinations.length) {
      context.go(widget.destinations[index].path);
    } else {
      context.push('/multiview');
    }
  }

  /// Routed pages live in the Navigator's own focus scope, so normal D-pad
  /// traversal never crosses into the sidebar. Hand off explicitly, and
  /// move through the rail manually: relying on directional traversal
  /// between the rail's outer Focus nodes and its inner InkWell nodes
  /// (in a nested scope inside a scrollable) made items unreachable.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    // Act on key-down only: handling key-up as well would step twice
    // per physical press.
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    // Nothing real focused (fresh launch, or after mouse-tap navigation):
    // seed focus on the first focusable descendant so D-pad traversal has
    // a starting leaf instead of dead-ending on the scope node. (An
    // autofocused ancestor scope traps traversal in scrollables instead.)
    final hasRealFocus =
        primary != null &&
        primary != _contentNode &&
        primary is! FocusScopeNode;
    final isDirectionOrSelect =
        event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.select;
    // LEFT from the bare content node means "go to the rail" — don't seed.
    final leftFromContentRoot =
        event.logicalKey == LogicalKeyboardKey.arrowLeft &&
        primary == _contentNode;
    if (!hasRealFocus && !leftFromContentRoot && isDirectionOrSelect) {
      if (_seedContentFocus()) return KeyEventResult.handled;
    }

    final railIndex = _railIndexOf(primary);
    if (railIndex != null) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowDown:
          final next = railIndex + 1;
          if (next <= _railMaxIndex) _focusRail(next);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
          if (railIndex > 0) _focusRail(railIndex - 1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowRight:
          if (!_seedContentFocus()) _contentNode.requestFocus();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowLeft:
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter:
        case LogicalKeyboardKey.select:
        case LogicalKeyboardKey.space:
          // Centre on the outer rail node (no InkWell focused to activate
          // it) still navigates; with the InkWell focused its own handler
          // consumes the key before it reaches us.
          _activateRail(railIndex);
          return KeyEventResult.handled;
        default:
          return KeyEventResult.ignored;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
        primary != null &&
        _isInContent(primary) &&
        widget.destinations.isNotEmpty) {
      // Hand off to the rail only at the left edge of the content (first
      // grid column, a full-width tile, ...). Elsewhere the default
      // traversal moves between cards. Entering the rail lands on the
      // currently selected destination.
      final rect = primary == _contentNode ? null : primary.rect;
      final contentRect = _contentNode.rect;
      final atLeftEdge =
          primary == _contentNode ||
          (rect != null && rect.left - contentRect.left < 48);
      if (atLeftEdge) {
        _focusRail(
          widget.selectedIndex.clamp(0, widget.destinations.length - 1),
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// Focuses the first match card in the content (falling back to the first
  /// focusable descendant). Returns false when nothing is focusable yet.
  bool _seedContentFocus() {
    FocusNode? firstAny;
    for (final descendant in _contentNode.descendants) {
      if (!descendant.canRequestFocus) continue;
      if (descendant.debugLabel == 'event-card') {
        descendant.requestFocus();
        return true;
      }
      firstAny ??= descendant;
    }
    firstAny?.requestFocus();
    return firstAny != null;
  }

  void _onSidebarFocus(bool focused) {
    if (focused) {
      _sidebarFocusCount++;
      if (!_expanded) setState(() => _expanded = true);
      return;
    }
    _sidebarFocusCount = (_sidebarFocusCount - 1).clamp(0, 99);
    // Moving between rail items fires lose/gain focus; wait for the next item
    // before deciding that focus really left for the content area.
    Future<void>.delayed(const Duration(milliseconds: 40), () {
      if (!mounted) return;
      if (_sidebarFocusCount == 0 && _expanded) {
        setState(() => _expanded = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    while (_navNodes.length < widget.destinations.length) {
      _navNodes.add(FocusNode());
    }
    // FocusNodes are appended only; never remove live ones during the build
    // pass since a previously focused node may still need disposal.
    return Scaffold(
      body: Focus(
        onKeyEvent: _handleKey,
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: _expanded ? 232 : 88,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(right: BorderSide(color: theme.dividerColor)),
              ),
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        _expanded ? 24 : 0,
                        28,
                        _expanded ? 24 : 0,
                        32,
                      ),
                      child: _expanded
                          ? const Row(
                              children: [
                                AppLogo(size: 52),
                                SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    'LUTAY\nSTREAMS',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.4,
                                      height: 1.1,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : const Center(child: AppLogo(size: 48)),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < widget.destinations.length; i++)
                              _NavItem(
                                focusNode: _navNodes[i],
                                destination: widget.destinations[i],
                                selected: i == widget.selectedIndex,
                                expanded: _expanded,
                                onFocusChange: _onSidebarFocus,
                                onTap: () =>
                                    context.go(widget.destinations[i].path),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.showMultiviewButton)
                      _MultiviewButton(
                        focusNode: _multiviewNode,
                        liveCount: widget.liveCount,
                        expanded: _expanded,
                        onFocusChange: _onSidebarFocus,
                      ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Focus(focusNode: _contentNode, child: widget.child),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.focusNode,
    required this.destination,
    required this.selected,
    required this.expanded,
    required this.onFocusChange,
    required this.onTap,
  });

  final FocusNode focusNode;
  final _Destination destination;
  final bool selected;
  final bool expanded;
  final ValueChanged<bool> onFocusChange;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  // The InkWell's own focus overlay is effectively invisible in this
  // theme, so the focused item draws its own ring — without it a remote
  // user cannot tell which rail item is focused.
  bool _focused = false;

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
    widget.onFocusChange(focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final destination = widget.destination;
    final selected = widget.selected;
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: _handleFocus,
      child: Semantics(
        selected: selected,
        label: destination.label,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            padding: EdgeInsets.symmetric(
              horizontal: widget.expanded ? 16 : 0,
              vertical: 14,
            ),
            alignment: widget.expanded
                ? Alignment.centerLeft
                : Alignment.center,
            decoration: BoxDecoration(
              color: _focused
                  ? theme.colorScheme.onSurface.withValues(alpha: 0.18)
                  : selected
                  ? theme.colorScheme.onSurface.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: _focused
                  ? Border.all(color: Colors.white, width: 1.8)
                  : selected
                  ? Border.all(color: theme.colorScheme.onSurface)
                  : null,
            ),
            child: Row(
              mainAxisSize: widget.expanded
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
                Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  size: 22,
                ),
                if (widget.expanded) ...[
                  const SizedBox(width: 18),
                  Flexible(
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MultiviewButton extends StatefulWidget {
  const _MultiviewButton({
    required this.focusNode,
    required this.liveCount,
    required this.expanded,
    required this.onFocusChange,
  });

  final FocusNode focusNode;
  final int liveCount;
  final bool expanded;
  final ValueChanged<bool> onFocusChange;

  @override
  State<_MultiviewButton> createState() => _MultiviewButtonState();
}

class _MultiviewButtonState extends State<_MultiviewButton> {
  // Driven by the OUTER node's onFocusChange (hasFocus, ancestor-
  // inclusive). The previous overlayColor approach never fired: the
  // shell focuses the outer node, so the inner button's own node never
  // reported WidgetState.focused.
  bool _focused = false;

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
    widget.onFocusChange(focused);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: _handleFocus,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: OutlinedButton.icon(
          onPressed: () => context.push('/multiview'),
          icon: const Icon(Icons.grid_view_outlined, size: 20),
          label: widget.expanded
              ? const Text('Multiview')
              : const SizedBox.shrink(),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.symmetric(
              vertical: 14,
              horizontal: widget.expanded ? 12 : 4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            side: BorderSide(
              color: _focused ? Colors.white : Colors.white24,
              width: _focused ? 2.5 : 1,
            ),
            backgroundColor: _focused ? Colors.white24 : null,
          ),
        ),
      ),
    );
  }
}

class _MobileShell extends StatelessWidget {
  const _MobileShell({
    required this.child,
    required this.destinations,
    required this.selectedIndex,
    required this.liveCount,
    required this.showMultiviewButton,
  });

  final Widget child;
  final List<_Destination> destinations;
  final int selectedIndex;
  final int liveCount;
  final bool showMultiviewButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Stack(
        children: [
          Padding(padding: const EdgeInsets.only(bottom: 92), child: child),
          Positioned(
            left: 14,
            right: 14,
            bottom: 12,
            child: Container(
              height: 66,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(34),
                border: Border.all(color: theme.dividerColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (var i = 0; i < destinations.length; i++) ...[
                    if (showMultiviewButton && i == destinations.length ~/ 2)
                      _centerItem(context),
                    _pillItem(
                      context,
                      destinations[i],
                      selected: i == selectedIndex,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pillItem(
    BuildContext context,
    _Destination destination, {
    required bool selected,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => context.go(destination.path),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? destination.selectedIcon : destination.icon,
              size: 21,
              color: selected
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
            const SizedBox(height: 3),
            Text(
              destination.label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 9,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _centerItem(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: () => context.push('/multiview'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: theme.colorScheme.onSurface,
                width: 1.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.graphic_eq_rounded,
                  size: 17,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 6),
                Text(
                  'Multiview',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          if (liveCount > 0)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Live Events $liveCount',
                style: TextStyle(
                  color: theme.colorScheme.surface,
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
