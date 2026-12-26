import 'package:better_player/better_player.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/domain/services/multiview_controller.dart';
import 'package:lutaystreams/domain/services/resolvers/ak47_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportzx_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';
import 'package:lutaystreams/domain/services/resolvers/webview_embed_resolver.dart';
import 'package:lutaystreams/domain/services/stream_resolver_service.dart';
import 'package:lutaystreams/features/multiview/multiview_screen.dart';
import 'package:lutaystreams/shared/widgets/event_card.dart';

/// No-op BetterPlayer platform so panes can construct/dispose controllers
/// in widget tests without a native implementation.
class _FakeBetterPlayerPlatform extends BetterPlayerPlatform {
  @override
  Future<int?> create({BufferingConfiguration? bufferingConfiguration}) async {
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int? textureId) =>
      const Stream<VideoEvent>.empty();

  @override
  Future<void> dispose(int? textureId) async {}

  @override
  Future<void> setDataSource(int? textureId, DataSource dataSource) async {}

  @override
  Future<void> play(int? textureId) async {}

  @override
  Future<void> pause(int? textureId) async {}

  @override
  Future<void> setVolume(int? textureId, double volume) async {}

  @override
  Future<void> setSpeed(int? textureId, double speed) async {}

  @override
  Future<void> setLooping(int? textureId, bool looping) async {}

  @override
  Future<void> setTrackParameters(
    int? textureId,
    int? width,
    int? height,
    int? bitrate,
  ) async {}

  @override
  Future<void> seekTo(int? textureId, Duration? position) async {}

  @override
  Future<Duration> getPosition(int? textureId) async => Duration.zero;

  @override
  Future<DateTime?> getAbsolutePosition(int? textureId) async => null;

  @override
  Future<void> setMixWithOthers(int? textureId, bool mixWithOthers) async {}

  @override
  Future<void> setupLogCallback(
    void Function({required int levelIndex, required String message})? callback,
  ) async {}
}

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

SportEvent _event(String id, String home, EventStatus status) {
  return SportEvent(
    id: id,
    title: '$home vs Opponent',
    sport: 'Football',
    league: 'Test League',
    homeTeam: home,
    awayTeam: 'Opponent',
    startTime: DateTime.utc(2026, 12, 13, 20),
    status: status,
    streams: <StreamSource>[
      StreamSource(
        id: '$id:s1',
        name: 'Best',
        url: 'https://x/$id.m3u8',
        providerId: 'test',
      ),
    ],
  );
}

void main() {
  setUp(() {
    BetterPlayerPlatform.instance = _FakeBetterPlayerPlatform();
  });

  group('MultiviewController audio focus', () {
    test('newest pane owns the audio; clearActive mutes all', () {
      final controller = MultiviewController(maxPanes: 4);
      final first = _event('e1', 'Alpha', EventStatus.live);
      final second = _event('e2', 'Beta', EventStatus.live);

      expect(controller.add(first, first.streams.single), isTrue);
      expect(controller.activeIndex, 0);
      expect(controller.add(second, second.streams.single), isTrue);
      expect(controller.activeIndex, 1);

      controller.clearActive();
      expect(controller.activeIndex, -1);

      controller.setActive(0);
      expect(controller.activeIndex, 0);

      controller.remove(0);
      expect(controller.panes, hasLength(1));
      expect(controller.activeIndex, 0);
    });

    test('add is rejected at max panes', () {
      final controller = MultiviewController(maxPanes: 1);
      final event = _event('e1', 'Alpha', EventStatus.live);
      expect(controller.add(event, event.streams.single), isTrue);
      expect(controller.isFull, isTrue);
      expect(controller.add(event, event.streams.single), isFalse);
    });
  });

  testWidgets('picker only lists live matches and tap adds a pane', (
    tester,
  ) async {
    // Realistic card sizes: the default test surface (with its wide fake
    // font metrics) overflows EventCard content at small grid cells.
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    final events = <SportEvent>[
      _event('live1', 'AlphaLive', EventStatus.live),
      _event('upcoming1', 'BetaUpcoming', EventStatus.upcoming),
      _event('finished1', 'GammaFinished', EventStatus.finished),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 13, 12);
          }),
          eventsProvider.overrideWith((ref) async => events),
          streamResolverProvider.overrideWithValue(_FakeStreamResolver(api)),
          multiviewProvider.overrideWith(
            (ref) => MultiviewController(maxPanes: 4),
          ),
        ],
        child: const MaterialApp(home: MultiviewScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Only the live match is pickable; empty state has no Add button yet.
    expect(find.text('AlphaLive'), findsOneWidget);
    expect(find.text('BetaUpcoming'), findsNothing);
    expect(find.text('GammaFinished'), findsNothing);
    expect(find.text('Add a match'), findsNothing);

    await tester.tap(find.text('AlphaLive'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    final element = tester.element(find.byType(MultiviewScreen));
    final container = ProviderScope.containerOf(element);
    final controller = container.read(multiviewProvider);
    expect(controller.panes, hasLength(1));
    expect(controller.panes.single.event.id, 'live1');
    expect(controller.activeIndex, 0);
    // With a pane on screen, the Add a match button appears (icon + tooltip).
    expect(find.byTooltip('Add a match'), findsOneWidget);

    // Let the pane's player-open timers (ASMS fetch, init timeout) elapse
    // so no fake-async timers leak past the test.
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('EventCard does not overflow in a short grid cell', (
    tester,
  ) async {
    // Regression: at TV font scales the card content is a few pixels
    // taller than its aspect-ratio cell ("BOTTOM OVERFLOWED BY 3.8
    // PIXELS" on every Home card). The content now scales down to fit.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final event = _event('live1', 'AlphaLive', EventStatus.live);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 13, 12);
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 219,
                height: 140,
                child: EventCard(
                  event: event,
                  width: double.infinity,
                  compact: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('AlphaLive'), findsOneWidget);
  });

  testWidgets('picker prefers a resolved source over an embed placeholder', (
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
          id: 'embed1',
          name: 'EmbedFirst',
          url: 'sportzx://123',
          kind: StreamKind.embed,
          isEmbed: true,
          providerId: 'sportzx2',
          providerPriority: 100,
        ),
        StreamSource(
          id: 'direct1',
          name: 'Direct',
          url: 'https://x/direct.m3u8',
          providerId: 'test',
          providerPriority: 10,
        ),
      ];
    final events = <SportEvent>[_event('live1', 'AlphaLive', EventStatus.live)];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 13, 12);
          }),
          eventsProvider.overrideWith((ref) async => events),
          streamResolverProvider.overrideWithValue(fake),
          multiviewProvider.overrideWith(
            (ref) => MultiviewController(maxPanes: 4),
          ),
        ],
        child: const MaterialApp(home: MultiviewScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('AlphaLive'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MultiviewScreen)),
    );
    final panes = container.read(multiviewProvider).panes;
    expect(panes, hasLength(1));
    // Despite the embed outranking it, the pane gets the direct source.
    expect(panes.single.source.url, 'https://x/direct.m3u8');
    expect(panes.single.source.isEmbed, isFalse);

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('pane source button swaps the pane source in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    const first = StreamSource(
      id: 's1',
      name: 'First',
      url: 'https://x/one.m3u8',
      providerId: 'test',
    );
    const second = StreamSource(
      id: 's2',
      name: 'Second',
      url: 'https://x/two.m3u8',
      providerId: 'test',
    );
    final event = _event('live1', 'AlphaLive', EventStatus.live);
    final controller = MultiviewController(maxPanes: 4);
    controller.add(event, first);
    final fake = _FakeStreamResolver(api)
      ..handler = (_) => const <StreamSource>[first, second];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 13, 12);
          }),
          eventsProvider.overrideWith((ref) async => <SportEvent>[event]),
          streamResolverProvider.overrideWithValue(fake),
          multiviewProvider.overrideWith((ref) => controller),
        ],
        child: const MaterialApp(home: MultiviewScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.panes.single.source.id, 's1');

    await tester.tap(find.byIcon(Icons.source_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Second'), findsOneWidget);
    await tester.tap(find.text('Second'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(controller.panes.single.source.id, 's2');

    // Flush player-open timers (ASMS fetch + init timeout + watchdog).
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });
}
