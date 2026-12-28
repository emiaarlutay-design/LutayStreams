import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/di/providers.dart';
import '../models/app_settings.dart';

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return SettingsRepository(ref.watch(sharedPreferencesProvider));
});

final settingsProvider = StateNotifierProvider<SettingsController, AppSettings>(
  (ref) {
    return SettingsController(ref.watch(settingsRepositoryProvider));
  },
);

class SettingsRepository {
  SettingsRepository(this._prefs);

  final SharedPreferences _prefs;
  static const _prefix = 'settings.';
  static const _sourceDefaultsVersionKey = '${_prefix}sourceDefaultsVersion';
  static const int _currentSourceDefaultsVersion = 11;

  /// Sources removed from the app. Purged from persisted settings so old
  /// installs cannot keep stale toggles for providers that no longer exist.
  static const Set<String> _removedSourceIds = <String>{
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
    'sportsbite',
    'damitv',
    'cricz74',
    'ak47',
    'playztv',
  };

  static const Set<String> _newSources = <String>{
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
  };

  AppSettings load() {
    var enabled =
        _stringSet('${_prefix}enabledSources')?.toSet() ??
        <String>{...const AppSettings().enabledSourceIds};
    final version = _prefs.getInt(_sourceDefaultsVersionKey) ?? 1;
    if (version < _currentSourceDefaultsVersion) {
      // One-time migration for installs created before these sources existed.
      enabled = <String>{...enabled, ..._newSources};
    }
    enabled.removeAll(_removedSourceIds);

    return AppSettings(
      enabledSourceIds: enabled,
      hideScores: _prefs.getBool('${_prefix}hideScores') ?? false,
      // Auto-play best source starts disabled: installs saved under an
      // older defaults version (when the default was on and the toggle had
      // no effect) are reset once by the version bump.
      autoPlayBest: version >= 8
          ? (_prefs.getBool('${_prefix}autoPlayBest') ?? false)
          : false,
      forceTvLayout: _prefs.getBool('${_prefix}forceTvLayout') ?? false,
      fplEnabled: _prefs.getBool('${_prefix}fplEnabled') ?? false,
      fplLeagueCode: _prefs.getString('${_prefix}fplLeagueCode') ?? '',
      // Highlights and the Multiview navigation button start enabled; installs
      // saved under older defaults versions are switched on once.
      highlightsEnabled: version >= 9
          ? (_prefs.getBool('${_prefix}highlightsEnabled') ?? true)
          : true,
      multiviewEnabled: version >= 9
          ? (_prefs.getBool('${_prefix}multiviewEnabled') ?? true)
          : true,
    );
  }

  Future<void> save(AppSettings settings) async {
    await _prefs.setStringList(
      '${_prefix}enabledSources',
      settings.enabledSourceIds.toList(),
    );
    await _prefs.setBool('${_prefix}hideScores', settings.hideScores);
    await _prefs.setBool('${_prefix}autoPlayBest', settings.autoPlayBest);
    await _prefs.setBool('${_prefix}forceTvLayout', settings.forceTvLayout);
    // Purge the removed max-panes setting (Multiview is fixed at four).
    await _prefs.remove('${_prefix}maxPanes');
    await _prefs.setBool('${_prefix}fplEnabled', settings.fplEnabled);
    await _prefs.setString('${_prefix}fplLeagueCode', settings.fplLeagueCode);
    await _prefs.setBool(
      '${_prefix}highlightsEnabled',
      settings.highlightsEnabled,
    );
    await _prefs.setBool(
      '${_prefix}multiviewEnabled',
      settings.multiviewEnabled,
    );
    // Purge removed feature toggles from older installs.
    await _prefs.remove('${_prefix}replaysEnabled');
    await _prefs.remove('${_prefix}standingsEnabled');
    await _prefs.remove('${_prefix}favoriteLeagues');
    // The migration marker is written last: if a write fails partway, the
    // next launch must still re-run the migration instead of skipping it.
    await _prefs.setInt(
      _sourceDefaultsVersionKey,
      _currentSourceDefaultsVersion,
    );
  }

  List<String>? _stringSet(String key) => _prefs.getStringList(key);
}

class SettingsController extends StateNotifier<AppSettings> {
  SettingsController(this._repository) : super(_repository.load());

  final SettingsRepository _repository;

  /// Serializes saves. Each save writes the whole settings snapshot, so two
  /// overlapping writes finishing out of order could persist an older state.
  Future<void> _saves = Future<void>.value();

  Future<void> update(AppSettings settings) {
    state = settings;
    final save = _saves.then((_) => _repository.save(settings));
    _saves = save.then<void>((_) {}, onError: (Object _) {});
    return save;
  }

  Future<void> patch(AppSettings Function(AppSettings current) builder) =>
      update(builder(state));

  void toggleSource(String id) {
    final next = Set<String>.from(state.enabledSourceIds);
    if (!next.remove(id)) next.add(id);
    patch((settings) => settings.copyWith(enabledSourceIds: next));
  }
}
