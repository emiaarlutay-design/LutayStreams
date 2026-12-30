import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/tv_nav_focus.dart';

import '../../core/constants/league_badges.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/sport_event.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/utils/league_filter.dart';
import '../../domain/providers.dart';
import '../../domain/services/event_popularity.dart';
import '../../shared/widgets/app_logo.dart';
import '../../shared/widgets/event_card.dart';
import '../../shared/widgets/feedback_states.dart';
import '../../shared/widgets/league_circle.dart';
import '../../shared/widgets/section_header.dart';

final homeLeagueFilterProvider = StateProvider<String?>((ref) => null);

/// Focus node for the centred TV Refresh button, so the TV shell can route
/// UP from it back to the top navigation bar.
final FocusNode _tvRefreshNode = FocusNode(debugLabel: 'tv-refresh');

final homeStatusFilterProvider = StateProvider<HomeStatusFilter>(
  (ref) => HomeStatusFilter.all,
);

enum HomeStatusFilter { all, live, today, upcoming }

extension HomeStatusFilterX on HomeStatusFilter {
  String labelWithCount(int count) => switch (this) {
    HomeStatusFilter.all => 'All ($count)',
    HomeStatusFilter.live => 'Live now ($count)',
    HomeStatusFilter.today => "Today's ($count)",
    HomeStatusFilter.upcoming => 'Upcoming ($count)',
  };
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncEvents = ref.watch(eventsProvider);
    final cachedEvents = ref.watch(cachedEventsProvider);
    final events = asyncEvents.value ?? cachedEvents;
    final leagueFilter = ref.watch(homeLeagueFilterProvider);
    final statusFilter = ref.watch(homeStatusFilterProvider);
    final forceTv = ref.watch(
      settingsProvider.select((settings) => settings.forceTvLayout),
    );
    final isWide = MediaQuery.sizeOf(context).shortestSide >= 480 || forceTv;
    final padding = isWide ? AppTheme.tvPagePadding : AppTheme.pagePadding;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLogo(size: 34),
            SizedBox(width: 10),
            Text('LutayStreams'),
          ],
        ),
        actions: [
          Focus(
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                tvNavFocusRequest.value?.call();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: IconButton(
              focusNode: _tvRefreshNode,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_outlined),
              onPressed: () => ref.invalidate(eventsProvider),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(eventRepositoryProvider).invalidate();
          ref.invalidate(eventsProvider);
          await ref.read(eventsProvider.future);
        },
        // A single sliver scroll view: cards are built lazily and only the
        // visible ones are in the tree, even with hundreds of fixtures.
        child: CustomScrollView(
          slivers: [
            if (asyncEvents.isLoading)
              const SliverToBoxAdapter(
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (events.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: asyncEvents.isLoading
                    ? const Padding(
                        padding: EdgeInsets.all(20),
                        child: LoadingState(rows: 5),
                      )
                    : const EmptyState(
                        icon: Icons.sports_outlined,
                        title: 'No fixtures yet',
                        message: 'Enable more sources in Settings → Sources.',
                      ),
              )
            else
              ..._feedSlivers(
                ref,
                events,
                isWide,
                padding,
                leagueFilter,
                statusFilter,
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
    );
  }

  List<Widget> _feedSlivers(
    WidgetRef ref,
    List<SportEvent> events,
    bool isWide,
    double padding,
    String? leagueFilter,
    HomeStatusFilter statusFilter,
  ) {
    var filtered = leagueFilter == null
        ? events
        : events
              .where((event) => LeagueFilter.key(event) == leagueFilter)
              .toList();

    // One ranking pass; subsets keep the resulting order.
    filtered = EventPopularity.sort(filtered);

    final now = DateTime.now();
    // One pass for all three subsets (each keeps the ranked order, and
    // live∩today overlap is preserved) with a single captured `now`.
    final live = <SportEvent>[];
    final today = <SportEvent>[];
    final upcoming = <SportEvent>[];
    for (final event in filtered) {
      final isLive = event.isLive;
      if (isLive) live.add(event);
      if (LeagueFilter.isToday(event.startTime, now: now)) today.add(event);
      if (!isLive && event.startTime.isAfter(now)) upcoming.add(event);
    }

    // Only competitions with a match today get a badge. Using all events here
    // keeps every today-competition available while one is selected.
    final todaysEvents = LeagueFilter.todays(events, now: now);
    final leagueGroups = <String, _LeagueGroup>{};
    final logosByLeague = <String, String>{};
    for (final event in todaysEvents) {
      final key = LeagueFilter.key(event);
      if (key.isEmpty) continue;
      final group = leagueGroups.putIfAbsent(
        key,
        () => _LeagueGroup(
          key: key,
          label: LeagueFilter.label(event),
          type: event.sportType,
        ),
      );
      group.count++;
      if (event.isLive) group.liveCount++;
      group.logo ??= LeagueFilter.logo(event);
      final logo = event.leagueLogo;
      if (logo != null && LeagueBadges.isImageSource(logo)) {
        logosByLeague.putIfAbsent(key, () => logo);
      }
    }
    final leagues = leagueGroups.values.toList()
      ..sort((a, b) {
        final byPopularity = LeagueBadges.popularity(b.label)
            .compareTo(LeagueBadges.popularity(a.label));
        if (byPopularity != 0) return byPopularity;
        final byLive = b.liveCount.compareTo(a.liveCount);
        if (byLive != 0) return byLive;
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.label.compareTo(b.label);
      });

    final visibleByStatus = switch (statusFilter) {
      HomeStatusFilter.all => filtered,
      HomeStatusFilter.live => live,
      HomeStatusFilter.today => today,
      HomeStatusFilter.upcoming => upcoming,
    };

    final slivers = <Widget>[];

    slivers.add(
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(padding, 8, padding, 0),
          child: SizedBox(
            height: 82,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: leagues.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return LeagueCircle(
                    label: 'All',
                    type: SportType.other,
                    count: todaysEvents.length,
                    selected: leagueFilter == null,
                    fallbackIcon: Icons.grid_view_outlined,
                    onTap: () =>
                        ref.read(homeLeagueFilterProvider.notifier).state =
                            null,
                  );
                }
                final league = leagues[index - 1];
                return LeagueCircle(
                  label: league.label,
                  type: league.type,
                  count: league.count,
                  logoUrl:
                      league.logo ??
                      LeagueFilter.logoForName(
                        league.label,
                        byLeague: logosByLeague,
                      ),
                  selected: leagueFilter == league.key,
                  onTap: () =>
                      ref.read(homeLeagueFilterProvider.notifier).state =
                          leagueFilter == league.key ? null : league.key,
                );
              },
            ),
          ),
        ),
      ),
    );

    slivers.add(
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(padding, 6, padding, 0),
          child: SizedBox(
            height: 42,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: HomeStatusFilter.values.length,
              itemBuilder: (context, index) {
                final filter = HomeStatusFilter.values[index];
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _FilterPill(
                    label: filter.labelWithCount(switch (filter) {
                      HomeStatusFilter.all => filtered.length,
                      HomeStatusFilter.live => live.length,
                      HomeStatusFilter.today => today.length,
                      HomeStatusFilter.upcoming => upcoming.length,
                    }),
                    selected: statusFilter == filter,
                    onTap: () =>
                        ref.read(homeStatusFilterProvider.notifier).state =
                            filter,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    slivers.addAll(
      _sectionSlivers(
        switch (statusFilter) {
          HomeStatusFilter.all => 'All matches · most viewed first',
          HomeStatusFilter.live => 'Live now · most viewed first',
          HomeStatusFilter.today => "Today's · most viewed first",
          HomeStatusFilter.upcoming => 'Upcoming · most viewed first',
        },
        visibleByStatus,
        isWide,
        padding,
      ),
    );
    return slivers;
  }

  List<Widget> _sectionSlivers(
    String title,
    List<SportEvent> events,
    bool isWide,
    double padding,
  ) {
    if (events.isEmpty) {
      return <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding, 18, padding, 18),
            child: Text(
              'No events in $title.',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
            ),
          ),
        ),
      ];
    }
    return <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(padding, 12, padding, 8),
          child: SectionHeader(title: title),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: padding),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.crossAxisExtent >= 1000
                ? 4
                : (constraints.crossAxisExtent >= 640 ? 3 : 2);
            return SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                childAspectRatio: isWide ? 1.45 : 1.5,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => EventCard(
                  key: ValueKey<String>(events[index].id),
                  event: events[index],
                  width: double.infinity,
                  compact: true,
                  autofocus: index == 0,
                ),
                childCount: events.length,
              ),
            );
          },
        ),
      ),
    ];
  }
}

class _LeagueGroup {
  _LeagueGroup({required this.key, required this.label, required this.type});

  final String key;
  final String label;
  final SportType type;
  int count = 0;
  int liveCount = 0;
  String? logo;
}

/// A pill whose selected state is a white outline — never a filled highlight,
/// so the label stays readable in the monochrome palette. Remote focus
/// thickens the outline to 3px (focused > selected) so the hovered pill
/// is obvious at TV distance.
class _FilterPill extends StatefulWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FilterPill> createState() => _FilterPillState();
}

class _FilterPillState extends State<_FilterPill> {
  final FocusNode _node = FocusNode(debugLabel: 'filter-pill');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    tvFilterPillNodes.value = <FocusNode>{...tvFilterPillNodes.value, _node};
  }

  @override
  void dispose() {
    tvFilterPillNodes.value = <FocusNode>{
      ...tvFilterPillNodes.value.where((node) => node != _node),
    };
    _node.dispose();
    super.dispose();
  }

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = widget.selected;
    // One focus node with explicit key activation: previously the outer Focus
    // and the InkWell's inner node were separate, so TV D-pad could highlight
    // a pill while Enter/Select had no onTap action in its ancestor chain.
    return Focus(
      focusNode: _node,
      onFocusChange: _handleFocus,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        button: true,
        selected: selected,
        label: widget.label,
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _focused || selected
                    ? theme.colorScheme.onSurface
                    : theme.dividerColor,
                width: _focused ? 3 : (selected ? 1.8 : 1),
              ),
            ),
            child: Text(
              widget.label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: selected || _focused
                    ? FontWeight.w800
                    : FontWeight.w600,
                color: (selected || _focused)
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
