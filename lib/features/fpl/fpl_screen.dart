import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/fpl_models.dart';
import '../../data/repositories/fpl_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../shared/widgets/feedback_states.dart';
import '../../shared/widgets/network_avatar.dart';

final fplStandingsProvider = FutureProvider.autoDispose<FplStandingsPage>((
  ref,
) {
  final settings = ref.watch(settingsProvider);
  if (!settings.hasFplLeague) {
    throw StateError('Enable FPL and enter a mini-league code in Settings');
  }
  return ref.watch(fplRepositoryProvider).standings(settings.fplLeagueCode);
});

final fplGameweekProvider = FutureProvider.autoDispose<FplGameweek?>((ref) {
  return ref.watch(fplRepositoryProvider).currentGameweek();
});

final fplSquadProvider = FutureProvider.family
    .autoDispose<List<FplSquadPlayer>, int>((ref, entryId) async {
      final week = await ref.watch(fplGameweekProvider.future);
      if (week == null) throw StateError('No current FPL gameweek');
      return ref.watch(fplRepositoryProvider).squad(entryId, week.id);
    });

class FplTeamArgs {
  const FplTeamArgs({
    required this.name,
    required this.eventTotal,
    required this.total,
  });

  final String name;
  final int eventTotal;
  final int total;
}

class FplScreen extends ConsumerWidget {
  const FplScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    if (!settings.hasFplLeague) {
      return Scaffold(
        appBar: AppBar(title: const Text('FPL')),
        body: EmptyState(
          icon: Icons.leaderboard_outlined,
          title: 'FPL mini-league is off',
          message: 'Enable it in Settings and enter your mini-league code.',
          action: ElevatedButton(
            onPressed: () => context.go('/settings'),
            child: const Text('Open settings'),
          ),
        ),
      );
    }

    final standings = ref.watch(fplStandingsProvider);
    final week = ref.watch(fplGameweekProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('FPL'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(fplStandingsProvider);
              ref.invalidate(fplGameweekProvider);
            },
          ),
        ],
      ),
      body: standings.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(20),
          child: LoadingState(rows: 8),
        ),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load the league',
          message: error.toString(),
          action: ElevatedButton(
            onPressed: () => ref.invalidate(fplStandingsProvider),
            child: const Text('Try again'),
          ),
        ),
        data: (page) => Column(
          children: [
            _LeagueHeader(
              league: page.league.name,
              gameweek: week.value?.name ?? 'Current gameweek',
              managers: page.standings.length,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(fplStandingsProvider);
                  await ref.read(fplStandingsProvider.future);
                },
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: page.standings.length,
                  itemBuilder: (context, index) {
                    final standing = page.standings[index];
                    return _StandingTile(standing: standing);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeagueHeader extends StatelessWidget {
  const _LeagueHeader({
    required this.league,
    required this.gameweek,
    required this.managers,
  });

  final String league;
  final String gameweek;
  final int managers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            league.toUpperCase(),
            style: theme.textTheme.labelLarge?.copyWith(
              letterSpacing: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$gameweek · $managers managers',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _StandingTile extends StatelessWidget {
  const _StandingTile({required this.standing});

  final FplStanding standing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final movement = standing.movement;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => context.push(
          '/fpl/team/${standing.entryId}',
          extra: FplTeamArgs(
            name: standing.entryName,
            eventTotal: standing.eventTotal,
            total: standing.total,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '${standing.rank}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              NetworkAvatar(
                url: standing.badgeUrl,
                label: standing.entryName,
                size: 38,
                icon: Icons.shield_outlined,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      standing.entryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      standing.playerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '+${standing.eventTotal}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${standing.total} pts',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 38,
                child: Text(
                  movement > 0
                      ? '+$movement'
                      : movement < 0
                      ? '$movement'
                      : '–',
                  textAlign: TextAlign.right,
                  style: theme.textTheme.labelSmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FplTeamScreen extends ConsumerWidget {
  const FplTeamScreen({required this.entryId, this.args, super.key});

  final int entryId;
  final FplTeamArgs? args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final squad = ref.watch(fplSquadProvider(entryId));
    final week = ref.watch(fplGameweekProvider).value;

    return Scaffold(
      appBar: AppBar(
        title: Text(args?.name ?? 'FPL team #$entryId'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(fplSquadProvider(entryId)),
          ),
        ],
      ),
      body: squad.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(20),
          child: LoadingState(rows: 10),
        ),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load the squad',
          message: error.toString(),
          action: ElevatedButton(
            onPressed: () => ref.invalidate(fplSquadProvider(entryId)),
            child: const Text('Try again'),
          ),
        ),
        data: (players) {
          if (players.isEmpty) {
            return const EmptyState(
              icon: Icons.people_outline,
              title: 'No picks yet',
              message: 'This manager has not submitted a squad this gameweek.',
            );
          }
          int pointsOf(bool bench) => players
              .where((p) => p.isBench == bench)
              .fold<int>(0, (sum, p) => sum + p.points * p.multiplier);

          final rows = <Widget>[
            _SquadSummary(
              gameweek: week?.name ?? 'Gameweek',
              gameweekPoints: args?.eventTotal ?? 0,
              totalPoints: args?.total ?? 0,
              startingPoints: pointsOf(false),
              benchPoints: pointsOf(true),
            ),
          ];
          String? position;
          for (final player in players.where((p) => !p.isBench)) {
            if (player.positionShort != position) {
              position = player.positionShort;
              rows.add(_PositionHeader(position));
            }
            rows.add(_PlayerTile(player: player));
          }
          final bench = players.where((p) => p.isBench).toList();
          if (bench.isNotEmpty) {
            rows.add(_BenchHeader(count: bench.length));
            for (final player in bench) {
              rows.add(_PlayerTile(player: player));
            }
          }
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(fplSquadProvider(entryId));
              await ref.read(fplSquadProvider(entryId).future);
            },
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: rows.length,
              itemBuilder: (context, index) => rows[index],
            ),
          );
        },
      ),
    );
  }
}

class _SquadSummary extends StatelessWidget {
  const _SquadSummary({
    required this.gameweek,
    required this.gameweekPoints,
    required this.totalPoints,
    required this.startingPoints,
    required this.benchPoints,
  });

  final String gameweek;
  final int gameweekPoints;
  final int totalPoints;
  final int startingPoints;
  final int benchPoints;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _Stat(label: gameweek, value: '+$gameweekPoints'),
                ),
                Container(width: 1, height: 36, color: theme.dividerColor),
                Expanded(
                  child: _Stat(label: 'Total', value: '$totalPoints pts'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Divider(color: theme.dividerColor, height: 1),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'STARTING XI  +$startingPoints',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(width: 1, height: 18, color: theme.dividerColor),
                Expanded(
                  child: Text(
                    'BENCH  +$benchPoints',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(label.toUpperCase(), style: theme.textTheme.labelSmall),
      ],
    );
  }
}

class _PositionHeader extends StatelessWidget {
  const _PositionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          letterSpacing: 1.2,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _BenchHeader extends StatelessWidget {
  const _BenchHeader({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(
        children: [
          Text(
            'BENCH ($count)',
            style: theme.textTheme.labelLarge?.copyWith(
              letterSpacing: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Divider(color: theme.dividerColor, height: 1)),
        ],
      ),
    );
  }
}

class _PlayerTile extends StatelessWidget {
  const _PlayerTile({required this.player});

  final FplSquadPlayer player;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final score = player.points * player.multiplier;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            NetworkAvatar(
              url: player.player.photoUrl,
              label: player.player.webName,
              size: 42,
              icon: Icons.person_outline,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          player.player.webName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (player.isCaptain || player.isViceCaptain) ...[
                        const SizedBox(width: 6),
                        Text(
                          player.isCaptain ? 'C' : 'V',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        player.positionShort,
                        style: theme.textTheme.bodySmall,
                      ),
                      if (player.clubShort != null) ...[
                        const SizedBox(width: 6),
                        NetworkAvatar(
                          url: player.player.clubBadgeUrl,
                          label: player.clubShort!,
                          size: 15,
                          icon: Icons.shield_outlined,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          player.clubShort!,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          player.fixtureLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              player.played
                  ? Icons.check_circle_outline
                  : Icons.schedule_outlined,
              size: 16,
              color: theme.colorScheme.onSurface.withValues(
                alpha: player.played ? 0.9 : 0.4,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 38,
              child: Text(
                '+$score',
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
