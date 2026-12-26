import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/core/router/app_router.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/domain/services/channel_matcher_service.dart';
import 'package:lutaystreams/domain/services/resolvers/ak47_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportzx_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';
import 'package:lutaystreams/domain/services/resolvers/webview_embed_resolver.dart';
import 'package:lutaystreams/domain/services/stream_resolver_service.dart';
import 'package:lutaystreams/features/event_detail/event_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStreamResolver extends StreamResolutionService {
  _FakeStreamResolver(ApiClient api)
    : super(
        dudeTv: DudeTvStreamResolver(api),
        sportzX: SportzXResolver(api),
        ak47: Ak47Resolver(api),
        sportify: SportifyResolver(api, SportifyEndpoints(api)),
        webViewProbe: WebViewEmbedProbe.instance,
      );

  List<StreamSource> Function(SportEvent event)? handler;

  @override
  Future<List<StreamSource>> resolve(
    SportEvent event, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    return handler?.call(event) ?? event.streams;
  }
}

void main() {
  testWidgets('tapping anywhere on a source card plays that source', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    final fake = _FakeStreamResolver(api)
      ..handler = (_) => const <StreamSource>[
        StreamSource(
          id: 's2',
          name: 'SourceTwo',
          url: 'https://x/two.m3u8',
          providerId: 'test',
          providerPriority: 10,
        ),
        StreamSource(
          id: 's1',
          name: 'SourceOne',
          url: 'https://x/one.m3u8',
          providerId: 'test',
          providerPriority: 90,
        ),
      ];
    final event = SportEvent(
      id: 'e1',
      title: 'Team A vs Team B',
      sport: 'Football',
      startTime: DateTime.utc(2026, 12, 16, 20),
      status: EventStatus.live,
      streams: const <StreamSource>[],
    );

    PlayerRouteArgs? captured;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const EventDetailScreen(eventId: 'e1'),
        ),
        GoRoute(
          path: '/player',
          builder: (context, state) {
            captured = state.extra as PlayerRouteArgs?;
            return const Scaffold(body: Text('player'));
          },
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          eventsProvider.overrideWith((ref) async => <SportEvent>[event]),
          streamResolverProvider.overrideWithValue(fake),
          eventChannelMatchesProvider('e1')
              .overrideWith((ref) async => const <ChannelMatch>[]),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('SourceOne'), findsOneWidget);
    expect(find.text('SourceTwo'), findsOneWidget);
    // The per-source Multiview button is gone from the picker.
    expect(find.byTooltip('Add to Multiview'), findsNothing);
    expect(find.byIcon(Icons.grid_view_outlined), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline), findsNWidgets(2));

    // Tap the source name itself (centre of the card), not the play icon.
    await tester.tap(find.text('SourceTwo'));
    await tester.pumpAndSettle();

    expect(find.text('player'), findsOneWidget);
    expect(captured, isNotNull);
    // Ranked best-first: SourceOne (priority 90) is index 0.
    expect(captured!.streams.map((s) => s.name), <String>[
      'SourceOne',
      'SourceTwo',
    ]);
    expect(captured!.initialIndex, 1);
    expect(captured!.streams[captured!.initialIndex].name, 'SourceTwo');
  });
}
