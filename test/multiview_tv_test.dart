import 'package:better_player/better_player.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/domain/services/multiview_controller.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportzx_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';
import 'package:lutaystreams/domain/services/resolvers/webview_embed_resolver.dart';
import 'package:lutaystreams/domain/services/stream_resolver_service.dart';
import 'package:lutaystreams/features/multiview/multiview_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBetterPlayerPlatform extends BetterPlayerPlatform {
  @override
  Future<int?> create({BufferingConfiguration? bufferingConfiguration}) async =>
      1;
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
        sportify: SportifyResolver(api, SportifyEndpoints(api)),
        webViewProbe: WebViewEmbedProbe.instance,
      );
}

SportEvent _event(String id, String title) => SportEvent(
  id: id,
  title: title,
  sport: 'Football',
  startTime: DateTime.utc(2026, 12, 26, 20),
  status: EventStatus.live,
);

const _source = StreamSource(
  id: 's1',
  name: 'Channel HD',
  url: 'https://x/one.m3u8',
  providerId: 'test',
);

class _RouteObserver extends NavigatorObserver {
  final List<String> pushed = <String>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name ?? 'unnamed');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  BetterPlayerPlatform.instance = _FakeBetterPlayerPlatform();

  Future<void> pumpGrid(
    WidgetTester tester,
    MultiviewController controller,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 26, 20);
          }),
          eventsProvider.overrideWith((ref) async => <SportEvent>[]),
          streamResolverProvider.overrideWithValue(_FakeStreamResolver(api)),
          multiviewProvider.overrideWith((ref) => controller),
        ],
        child: const MaterialApp(home: MultiviewScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Map<String, FocusNode> focusNodes(WidgetTester tester) {
    return <String, FocusNode>{
      for (final focus in tester.widgetList<Focus>(find.byType(Focus)))
        if (focus.focusNode?.debugLabel != null)
          focus.focusNode!.debugLabel!: focus.focusNode!,
    };
  }

  testWidgets('TV D-pad walks panes and pane buttons deterministically', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    for (var i = 0; i < 4; i++) {
      controller.add(_event('e$i', 'Match $i'), _source);
    }
    await pumpGrid(tester, controller);
    final nodes = focusNodes(tester);
    expect(nodes.containsKey('mv-pane-0'), isTrue);
    expect(nodes.containsKey('mv-btn-3-close'), isTrue);

    // Pane surface navigation: right from A -> B, left -> A, down -> C.
    nodes['mv-pane-0']!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-pane-1']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-pane-0']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-pane-2']);

    // Up from a top-row pane reaches the top bar.
    nodes['mv-pane-0']!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-top-back']);

    // Button lattice: A's close button -> right -> B's source button,
    // then down -> D's source button (crossing pane edges).
    nodes['mv-btn-0-close']!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-btn-1-source']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-btn-3-source']);

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('panes maximize screen space and fit video without stretching', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    controller.add(_event('e0', 'Match 0'), _source);
    controller.add(_event('e1', 'Match 1'), _source);
    await pumpGrid(tester, controller);

    // No separate top bar: the whole 1600x900 viewport belongs to the panes,
    // with only a small 4px edge inset and a 6px gutter between them.
    expect(find.text('Multiview'), findsNothing);
    expect(find.text('Back'), findsOneWidget);
    expect(find.byTooltip('Add a match'), findsOneWidget);
    final paneRects = tester
        .widgetList<Focus>(find.byType(Focus))
        .where((f) => f.focusNode?.debugLabel?.startsWith('mv-pane-') == true)
        .map((f) => tester.getRect(find.byWidget(f)))
        .toList();
    expect(paneRects.length, 2);
    for (final rect in paneRects) {
      expect(rect.width, closeTo(793, 2));
      expect(rect.height, closeTo(892, 2));
    }
    // Transparent pills sit at the top corners, not in a reserved bar.
    final backRect = tester.getRect(
      find.byWidget(
        tester
            .widgetList<Focus>(find.byType(Focus))
            .firstWhere((f) => f.focusNode?.debugLabel == 'mv-top-back'),
      ),
    );
    expect(backRect.top, lessThan(60));
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('tapping a pane shows buttons and never opens the player', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    final controller = MultiviewController();
    controller.add(_event('e0', 'Match 0'), _source);
    controller.add(_event('e1', 'Match 1'), _source);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    final observer = _RouteObserver();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 26, 20);
          }),
          eventsProvider.overrideWith((ref) async => <SportEvent>[]),
          streamResolverProvider.overrideWithValue(_FakeStreamResolver(api)),
          multiviewProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(
          navigatorObservers: [observer],
          home: const MultiviewScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Hide the chrome, then tap the pane surface.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .every((w) => w.opacity == 0),
      isTrue,
    );
    // Tap near the middle of the first pane (away from its corner buttons).
    final paneRect = tester
        .widgetList<GestureDetector>(find.byType(GestureDetector))
        .map((gd) => tester.getRect(find.byWidget(gd)))
        .firstWhere((rect) => rect.width > 300 && rect.height > 150);
    await tester.tapAt(Offset(paneRect.center.dx, paneRect.top + 60));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .any((w) => w.opacity == 1),
      isTrue,
      reason: 'tap reveals pane buttons',
    );
    expect(
      observer.pushed.where((r) => r.contains('player')),
      isEmpty,
      reason: 'tap never opens the player',
    );

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('audio button switches audible pane; hover does not', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    for (var i = 0; i < 4; i++) {
      controller.add(_event('e$i', 'Match $i'), _source);
    }
    controller.setActive(0);
    await pumpGrid(tester, controller);
    final nodes = focusNodes(tester);

    // Moving focus to another pane must NOT steal audio.
    nodes['mv-pane-2']!.requestFocus();
    await tester.pump();
    expect(controller.activeIndex, 0);

    // Pressing that pane's audio button switches audio to it.
    nodes['mv-btn-2-audio']!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(controller.activeIndex, 2);

    // Pressing audio on the already-audible pane keeps exactly one pane
    // audible — never silently mutes every pane.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(controller.activeIndex, 2);

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('pane chrome fades after 5s idle and returns on any remote key', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    controller.add(_event('e0', 'Match 0'), _source);
    await pumpGrid(tester, controller);
    final nodes = focusNodes(tester);
    nodes['mv-pane-0']!.requestFocus();
    await tester.pump();

    expect(find.text('Channel HD'), findsOneWidget);
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .any((w) => w.opacity == 1),
      isTrue,
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .any((w) => w.opacity == 0),
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .any((w) => w.opacity == 1),
      isTrue,
    );

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('unregistered focus reclaims deterministic D-pad routing', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    controller.add(_event('e0', 'Match 0'), _source);
    controller.add(_event('e1', 'Match 1'), _source);
    await pumpGrid(tester, controller);
    final nodes = focusNodes(tester);

    // Simulate the focus restoration that happens when the picker route pops:
    // primaryFocus sits on a plain Focus node with no registered target.
    final unregistered = nodes['mv-grid']!;
    unregistered.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, unregistered);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-top-back']);

    unregistered.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, nodes['mv-pane-0']);

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('TV select activates Multiview top bar back and add buttons', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = MultiviewController();
    controller.add(_event('e0', 'Match 0'), _source);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(dio: Dio());
    final observer = _RouteObserver();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWith((ref) async* {
            yield DateTime.utc(2026, 12, 26, 20);
          }),
          eventsProvider.overrideWith((ref) async => <SportEvent>[]),
          streamResolverProvider.overrideWithValue(_FakeStreamResolver(api)),
          multiviewProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(
          navigatorObservers: [observer],
          home: const MultiviewScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final nodes = focusNodes(tester);

    nodes['mv-top-add']!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(
      observer.pushed.length,
      2,
      reason: 'initial route plus the match picker',
    );

    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
  });
}
