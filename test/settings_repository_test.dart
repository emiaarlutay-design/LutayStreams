import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/app_settings.dart';
import 'package:lutaystreams/data/repositories/settings_repository.dart';
import 'package:lutaystreams/data/sources/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingSettingsRepository extends SettingsRepository {
  _RecordingSettingsRepository(super.prefs);

  final List<AppSettings> saves = <AppSettings>[];
  Completer<void>? gate;

  @override
  AppSettings load() => const AppSettings();

  @override
  Future<void> save(AppSettings settings) async {
    saves.add(settings);
    final pending = gate;
    if (pending != null) await pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings saves are serialized and the latest snapshot wins', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repository = _RecordingSettingsRepository(prefs);
    final controller = SettingsController(repository);
    repository.gate = Completer<void>();

    final first = controller.update(const AppSettings(hideScores: true));
    final second = controller.update(const AppSettings(hideScores: false));
    await Future<void>.delayed(Duration.zero);

    // The second save must wait for the first instead of racing it.
    expect(repository.saves.length, 1);
    repository.gate!.complete();
    await Future.wait(<Future<void>>[first, second]);

    expect(repository.saves.length, 2);
    expect(repository.saves.last.hideScores, isFalse);
    controller.dispose();
  });

  test('removed providers are no longer registered as sources', () {
    const removed = <String>[
      'timstreams',
      'ppvst',
      'scorezone',
      'streamfree',
      'damitv',
      'cricz74',
      'ak47',
      'playztv',
    ];
    final registered = SourceRegistry.eventSources
        .map((source) => source.id)
        .toSet();
    for (final id in removed) {
      expect(SourceRegistry.find(id), isNull);
      expect(registered, isNot(contains(id)));
      expect(const AppSettings().enabledSourceIds, isNot(contains(id)));
    }
    // Restored providers must be registered and enabled by default.
    for (final id in <String>['dudetv', 'crexify', 'geesports', 'aksports']) {
      expect(SourceRegistry.find(id), isNotNull);
      expect(const AppSettings().enabledSourceIds, contains(id));
    }
  });

  test('removed providers are purged from persisted settings', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.enabledSources': <String>[
        'dudetv',
        'timstreams',
        'ppvst',
        'scorezone',
        'streamfree',
        'cinevid',
        'cdnlive',
        'daddylive',
        'iptv_org_sports',
        'freetv',
        'romaxa55',
        'doms9_live',
        'devgaminger',
        'drewlive',
        'ak47',
        'playztv',
      ],
      'settings.sourceDefaultsVersion': 4,
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs).load();

    expect(settings.enabledSourceIds, <String>{
      'dudetv',
      'sportzx',
      'cricify',
      'livxow',
      'playfy',
      'sktech',
      'sportzx2',
      'crexify',
      'geesports',
      'aksports',
    });
  });

  test('auto-play best source starts disabled on older installs', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.autoPlayBest': true,
      'settings.sourceDefaultsVersion': 7,
    });
    final prefs = await SharedPreferences.getInstance();
    expect(SettingsRepository(prefs).load().autoPlayBest, isFalse);
  });

  test(
    'auto-play best source respects the toggle on current installs',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'settings.autoPlayBest': true,
        'settings.sourceDefaultsVersion': 8,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(SettingsRepository(prefs).load().autoPlayBest, isTrue);
    },
  );
}
