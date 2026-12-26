import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/di/providers.dart';
import 'package:lutaystreams/data/repositories/settings_repository.dart';
import 'package:lutaystreams/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'FPL League ID is saved via the Save button and closes the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'settings.fplEnabled': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('FPL League ID'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(container.read(settingsProvider).fplLeagueCode, isEmpty);

      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).fplLeagueCode, '123456');
      expect(find.text('FPL League ID: 123456'), findsOneWidget);
      // Focus moved off the text field so the TV keyboard closes and DOWN can
      // continue through Settings instead of bouncing back into the field.
      final field = tester.widget<TextField>(find.byType(TextField));
      final saveButton = tester.widget<FilledButton>(
        find.byType(FilledButton).first,
      );
      expect(FocusManager.instance.primaryFocus, isNot(field.focusNode));
      expect(FocusManager.instance.primaryFocus, saveButton.focusNode);
    },
  );
}
