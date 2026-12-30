import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/platform/platform_detector.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/providers.dart';
import '../../shared/widgets/app_loading_screen.dart';
import 'tv_nav_focus.dart';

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
      if (highlightsEnabled) _destinationHighlights,
      if (hasFplLeague) _destinationFpl,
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

/// One icon-only button in the top navigation bar.
class _NavEntry {
  const _NavEntry({this.destinationIndex, this.multiview = false});

  final int? destinationIndex;
  final bool multiview;
}

class _TvShellState extends State<_TvShell> {
  final List<FocusNode> _navNodes = <FocusNode>[];
  final FocusNode _contentNode = FocusNode(debugLabel: 'shell-content');

  @override
  void initState() {
    super.initState();
    tvNavFocusRequest.value = () =>
        _focusNav(_selectedNavIndex(_entries), _entries);
  }

  @override
  void dispose() {
    tvNavFocusRequest.value = null;
    for (final node in _navNodes) {
      node.dispose();
    }
    _navNodes.clear();
    _contentNode.dispose();
    super.dispose();
  }

  /// TV bar order: Home, Highlights, FPL, Multiview, Settings.
  List<_NavEntry> get _entries {
    final list = <_NavEntry>[];
    for (var i = 0; i < widget.destinations.length; i++) {
      if (widget.showMultiviewButton &&
          widget.destinations[i].path == '/settings') {
        list.add(const _NavEntry(multiview: true));
      }
      list.add(_NavEntry(destinationIndex: i));
    }
    if (widget.showMultiviewButton && !list.any((e) => e.multiview)) {
      list.add(const _NavEntry(multiview: true));
    }
    return list;
  }

  int _selectedNavIndex(List<_NavEntry> entries) {
    final index = entries.indexWhere(
      (e) => e.destinationIndex == widget.selectedIndex,
    );
    return index < 0 ? 0 : index;
  }

  /// Index of the top-bar item [node] belongs to, or null when focus is
  /// elsewhere. Walks ancestors too: directional traversal may land on the
  /// inner InkWell node rather than the outer node in [_navNodes].
  int? _navIndexOf(FocusNode? node) {
    if (node == null) return null;
    for (final candidate in <FocusNode>[node, ...node.ancestors]) {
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

  void _focusNav(int index, List<_NavEntry> entries) {
    if (entries.isEmpty) return;
    _navNodes[index.clamp(0, entries.length - 1)].requestFocus();
  }

  void _activateNav(int index, List<_NavEntry> entries) {
    if (index < 0 || index >= entries.length) return;
    final entry = entries[index];
    if (entry.multiview) {
      context.push('/multiview');
    } else {
      context.go(widget.destinations[entry.destinationIndex!].path);
    }
  }

  /// Top bar -> content. Starts on the first match card (existing TV
  /// behaviour), falling back to the first focusable content descendant.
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

  bool _isTopmostInContent(FocusNode primary) {
    final contentTop = _contentNode.rect.top;
    final myTop = primary.rect.top;
    if (myTop <= contentTop + 4) return true;
    for (final descendant in _contentNode.descendants) {
      // Ignore focus *scopes* (route/Navigator scopes span the whole screen
      // and are never visual controls) — only real leaf focusables count.
      if (descendant == primary ||
          descendant is FocusScopeNode ||
          !descendant.canRequestFocus) {
        continue;
      }
      final rect = descendant.rect;
      if (rect.width <= 0 || rect.height <= 0) continue;
      if (rect.top < myTop - 4) return false;
    }
    return true;
  }

  bool _isFilterPill(FocusNode node) => tvFilterPillNodes.value.any(
    (pill) => pill == node || pill == node.parent,
  );

  bool _focusFilterPill() {
    for (final descendant in _contentNode.descendants) {
      if (descendant.canRequestFocus && _isFilterPill(descendant)) {
        descendant.requestFocus();
        return true;
      }
    }
    return false;
  }

  /// Explicit D-pad routing between the routed page's focus scope and the
  /// top bar. Left/Right move along the bar; Down enters content; Up from
  /// the top of content reaches Home's filter pills, then the bar.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    final entries = _entries;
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
    final upFromContentRoot =
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        primary == _contentNode;
    if (!hasRealFocus && !upFromContentRoot && isDirectionOrSelect) {
      if (_seedContentFocus()) return KeyEventResult.handled;
    }

    final navIndex = _navIndexOf(primary);
    if (navIndex != null) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowLeft:
          if (navIndex > 0) _focusNav(navIndex - 1, entries);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowRight:
          if (navIndex < entries.length - 1) {
            _focusNav(navIndex + 1, entries);
          }
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown:
          if (!_seedContentFocus()) _contentNode.requestFocus();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter:
        case LogicalKeyboardKey.select:
        case LogicalKeyboardKey.space:
          _activateNav(navIndex, entries);
          return KeyEventResult.handled;
        default:
          return KeyEventResult.ignored;
      }
    }

    // Any focus outside the content subtree and outside the top bar (the
    // centred AppBar Refresh on Home/Highlights, or any other page chrome)
    // must hand UP straight to the top navigation bar. No debugLabel or pixel
    // threshold: safe on every TV size and SafeArea inset.
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        primary != null &&
        _navIndexOf(primary) == null &&
        !_isInContent(primary)) {
      _focusNav(_selectedNavIndex(entries), entries);
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        primary != null &&
        _isInContent(primary)) {
      final pillFocused = <FocusNode>[
        primary,
        ...primary.ancestors,
      ].any(_isFilterPill);
      if (pillFocused) {
        _focusNav(_selectedNavIndex(entries), entries);
        return KeyEventResult.handled;
      }
      // Hand off to the top bar when there is no focusable content above the
      // current node (Settings' section cards put the first control ~60px
      // below the content edge, so a fixed pixel threshold trapped UP).
      if (primary == _contentNode || _isTopmostInContent(primary)) {
        // On Home, UP from the card grid lands on the status filter pills so
        // Live / Today / Upcoming are selectable. Coming from the AppBar
        // refresh button (above the pills) must NOT bounce back down into
        // them — go straight to the top navigation bar.
        final pillTops = <double>[
          for (final node in _contentNode.descendants)
            if (node.canRequestFocus &&
                _isFilterPill(node) &&
                node.rect.height > 0)
              node.rect.top,
        ];
        final pillTop = pillTops.isEmpty
            ? null
            : pillTops.reduce((a, b) => a < b ? a : b);
        final fromBelowPills =
            pillTop != null && primary.rect.top > pillTop + 4;
        if (fromBelowPills && _focusFilterPill()) {
          return KeyEventResult.handled;
        }
        _focusNav(_selectedNavIndex(entries), entries);
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
        primary == _contentNode) {
      _focusNav(_selectedNavIndex(entries), entries);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = _entries;
    while (_navNodes.length < entries.length) {
      _navNodes.add(FocusNode(debugLabel: 'tv-nav-${_navNodes.length}'));
    }
    return Scaffold(
      body: Focus(
        onKeyEvent: _handleKey,
        child: Column(
          children: [
            Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(bottom: BorderSide(color: theme.dividerColor)),
              ),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 76,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    // Icons spread evenly across the whole top width; no extra
                    // logo row. Only the active section shows its name.
                    child: Row(
                      children: [
                        for (var i = 0; i < entries.length; i++)
                          Expanded(
                            child: Center(
                              child: _TopNavItem(
                                focusNode: _navNodes[i],
                                entry: entries[i],
                                destinations: widget.destinations,
                                selected:
                                    entries[i].destinationIndex ==
                                    widget.selectedIndex,
                                onTap: () => _activateNav(i, entries),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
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

/// Top-bar destination: icon-only when inactive (and always for Multiview),
/// with the section name beside the icon only while that section is active.
class _TopNavItem extends StatefulWidget {
  const _TopNavItem({
    required this.focusNode,
    required this.entry,
    required this.destinations,
    required this.selected,
    required this.onTap,
  });

  final FocusNode focusNode;
  final _NavEntry entry;
  final List<_Destination> destinations;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TopNavItem> createState() => _TopNavItemState();
}

class _TopNavItemState extends State<_TopNavItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final label = entry.multiview
        ? 'Multiview'
        : widget.destinations[entry.destinationIndex!].label;
    final icon = entry.multiview
        ? Icons.graphic_eq_rounded
        : (widget.selected
              ? widget.destinations[entry.destinationIndex!].selectedIcon
              : widget.destinations[entry.destinationIndex!].icon);
    final showLabel = widget.selected && !entry.multiview;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        child: Semantics(
          selected: widget.selected,
          label: label,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(14),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _focused
                    ? theme.colorScheme.onSurface.withValues(alpha: 0.20)
                    : widget.selected
                    ? theme.colorScheme.onSurface.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                border: _focused
                    ? Border.all(color: Colors.white, width: 2.2)
                    : widget.selected
                    ? Border.all(color: theme.colorScheme.onSurface)
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 26),
                  if (showLabel) ...[
                    const SizedBox(width: 10),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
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
