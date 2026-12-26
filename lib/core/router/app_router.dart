import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';
import '../../features/event_detail/event_detail_screen.dart';
import '../../features/fpl/fpl_screen.dart';
import '../../features/highlights/highlights_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/multiview/multiview_screen.dart';
import '../../features/player/video_player_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/shell/app_shell.dart';

class PlayerRouteArgs {
  const PlayerRouteArgs({
    required this.event,
    required this.streams,
    this.initialIndex = 0,
  });

  final SportEvent event;
  final List<StreamSource> streams;
  final int initialIndex;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    debugLogDiagnostics: false,
    routes: [
      ShellRoute(
        builder: (context, state, child) {
          return AppShell(currentPath: state.uri.path, child: child);
        },
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: HomeScreen()),
          ),
          GoRoute(
            path: '/fpl',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: FplScreen()),
          ),
          GoRoute(
            path: '/highlights',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: HighlightsScreen()),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SettingsScreen()),
          ),
          GoRoute(
            path: '/fpl/team/:id',
            builder: (context, state) => FplTeamScreen(
              entryId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0,
              args: state.extra as FplTeamArgs?,
            ),
          ),
          GoRoute(
            path: '/event/:id',
            builder: (context, state) =>
                EventDetailScreen(eventId: state.pathParameters['id'] ?? ''),
          ),
        ],
      ),
      GoRoute(
        path: '/player',
        builder: (context, state) {
          final args = state.extra as PlayerRouteArgs?;
          if (args == null) {
            return const Scaffold(
              body: Center(child: Text('No stream selected')),
            );
          }
          return VideoPlayerScreen(args: args);
        },
      ),
      GoRoute(
        path: '/multiview',
        builder: (context, state) => const MultiviewScreen(),
      ),
    ],
    errorBuilder: (context, state) =>
        Scaffold(body: Center(child: Text('Page not found: ${state.uri}'))),
  );
});
