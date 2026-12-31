import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/constants/app_constants.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/domain/providers.dart';
import 'package:lutaystreams/features/shell/app_shell.dart';
import 'package:lutaystreams/shared/widgets/app_loading_screen.dart';
import 'package:lutaystreams/shared/widgets/app_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('loading screen shows crest inside a spinner ring', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AppLoadingScreen()));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(AppLogo), findsOneWidget);
    expect(find.text(AppConstants.appName), findsOneWidget);
    expect(find.text(AppConstants.tagline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shell shows loading screen until first events land', (
    tester,
  ) async {
    // Realistic Android TV size: the test host is not Android, so emulate an
    // Android target platform to exercise TV form-factor detection.
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final completer = Completer<List<SportEvent>>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          eventsProvider.overrideWith((ref) => completer.future),
        ],
        child: const MaterialApp(
          home: AppShell(currentPath: '/', child: Text('content')),
        ),
      ),
    );
    await tester.pump();

    // Still fetching (and nothing cached): spinner, no content yet.
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.text('content'), findsNothing);

    completer.complete(const <SportEvent>[]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Fetch landed: normal shell content takes over.
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(find.text('content'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
