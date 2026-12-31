import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/app_settings.dart';
import 'package:lutaystreams/data/models/highlight.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/repositories/event_cache.dart';
import 'package:lutaystreams/data/repositories/event_repository.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/features/shell/app_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEventRepository extends EventRepository {
  _FakeEventRepository(super.api, super.settings, super.cache);

  int forcedFetches = 0;

  @override
  Future<List<SportEvent>> fetchAll({bool force = false}) async {
    if (force) forcedFetches++;
    return const <SportEvent>[];
  }
}

void main() {
  testWidgets('returning to the app refreshes matches and highlights', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = _FakeEventRepository(
      ApiClient(dio: Dio()),
      const AppSettings(),
      EventCache(prefs),
    );
    final eventsCompleter = Completer<List<SportEvent>>();
    final highlightsCompleter = Completer<List<HighlightItem>>();
    var eventsBuilds = 0;
    var highlightsBuilds = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          eventRepositoryProvider.overrideWithValue(repo),
          eventsProvider.overrideWith((ref) {
            eventsBuilds++;
            return eventsCompleter.future;
          }),
          highlightsProvider.overrideWith((ref) {
            highlightsBuilds++;
            return highlightsCompleter.future;
          }),
        ],
        child: MaterialApp(
          home: AppShell(
            currentPath: '/',
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(highlightsProvider);
                return const Text('content');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(eventsBuilds, 1);

    // Splash phase (no cache yet): content not built, highlights not read.
    eventsCompleter.complete(const <SportEvent>[]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('content'), findsOneWidget);
    expect(highlightsBuilds, 1);
    expect(repo.forcedFetches, 0);

    // Returning to the app: forced fetch + provider rebuilds.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(repo.forcedFetches, 1);
    expect(eventsBuilds, greaterThan(1));
    expect(highlightsBuilds, greaterThan(1));
    expect(tester.takeException(), isNull);
  });
}
