import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/features/home/home_screen.dart';
import 'package:lutaystreams/features/settings/settings_screen.dart';
import 'package:lutaystreams/features/shell/app_shell.dart';
import 'package:lutaystreams/shared/widgets/app_logo.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void useTvPlatform() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  Future<ProviderContainer> makeContainer() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final event = SportEvent(
      id: 'e1',
      title: 'Alpha vs Beta',
      sport: 'Football',
      startTime: DateTime.now(),
      status: EventStatus.live,
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        clockProvider.overrideWith((ref) async* {
          yield DateTime.now();
        }),
        eventsProvider.overrideWith((ref) async => <SportEvent>[event]),
        cachedEventsProvider.overrideWith((ref) => <SportEvent>[event]),
        liveEventsProvider.overrideWith((ref) => <SportEvent>[event]),
      ],
    );
  }

  testWidgets('TV top bar spreads icons and labels only the active section', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    useTvPlatform();
    final container = await makeContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: AppShell(currentPath: '/', child: Text('content')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The extra logo is gone; nav icons spread across the full top width.
    expect(find.byType(AppLogo), findsNothing);
    final navNodes = tester
        .widgetList<Focus>(find.byType(Focus))
        .where((w) => w.focusNode?.debugLabel?.startsWith('tv-nav-') ?? false)
        .toList();
    expect(navNodes.length, greaterThanOrEqualTo(4));
    // Only the active section shows its name; inactive ones stay icon-only.
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Highlights'), findsNothing);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('Home status pills activate with TV remote select', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    useTvPlatform();
    final container = await makeContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final pills = tester
        .widgetList<Focus>(find.byType(Focus))
        .where((w) => w.focusNode?.debugLabel == 'filter-pill')
        .toList();
    expect(pills, hasLength(HomeStatusFilter.values.length));
    expect(container.read(homeStatusFilterProvider), HomeStatusFilter.all);

    // Focus the "Live now" pill (index 1) and press the TV remote centre key.
    pills[1].focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(container.read(homeStatusFilterProvider), HomeStatusFilter.live);
  });

  testWidgets('TV logo left, refresh right, UP still reaches top nav bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    useTvPlatform();
    final container = await makeContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: AppShell(currentPath: '/', child: HomeScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Brand crest on the left, Refresh on the right.
    final logo = tester.getCenter(find.byType(AppLogo));
    final refresh = tester.getCenter(find.byTooltip('Refresh'));
    expect(logo.dx, lessThan(200));
    expect(refresh.dx, greaterThan(1400));

    // Focus the right-hand TV Refresh button, then press UP.
    final refreshFocus = tester
        .widgetList<Focus>(find.byType(Focus))
        .map((f) => f.focusNode)
        .firstWhere((node) => node?.debugLabel == 'tv-refresh');
    expect(refreshFocus, isNotNull);
    refreshFocus!.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, refreshFocus);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel?.startsWith('tv-nav-') ??
          false,
      isTrue,
      reason: 'UP from the refresh button reaches the top navigation bar',
    );
  });

  testWidgets('UP from the top of Settings returns to the top navigation bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    useTvPlatform();
    final container = await makeContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: AppShell(currentPath: '/settings', child: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final firstSwitch = find.byType(SwitchListTile).first;
    expect(firstSwitch, findsOneWidget);
    // InkWell's Focus creates its node internally, so read it off the State.
    FocusNode? switchFocus;
    void findFocus(Element element) {
      if (switchFocus != null) return;
      if (element is StatefulElement && element.widget is Focus) {
        final node = (element.state as dynamic).focusNode as FocusNode?;
        if (node != null) {
          switchFocus = node;
          return;
        }
      }
      element.visitChildren(findFocus);
    }

    findFocus(tester.element(firstSwitch));
    expect(
      switchFocus,
      isNotNull,
      reason: 'first SwitchListTile has a FocusNode',
    );
    switchFocus!.requestFocus();
    await tester.pump();
    final before = FocusManager.instance.primaryFocus;
    expect(before, switchFocus);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    final after = FocusManager.instance.primaryFocus;
    expect(
      after?.debugLabel?.startsWith('tv-nav-') ?? false,
      isTrue,
      reason: 'UP from the top of Settings must reach the top nav bar',
    );
  });
}
