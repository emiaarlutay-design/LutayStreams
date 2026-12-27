import 'package:equatable/equatable.dart';

/// Persisted user preferences. Ads are deliberately not configurable.
class AppSettings extends Equatable {
  const AppSettings({
    this.enabledSourceIds = const <String>{
      'dudetv',
      'thesportsdb',
      'sportzx',
      'ak47',
      'cricify',
      'livxow',
      'playfy',
      'playztv',
      'sktech',
      'sportzx2',
      'crexify',
      'geesports',
      'aksports',
    },
    this.hideScores = false,
    this.autoPlayBest = false,
    this.forceTvLayout = false,
    this.fplEnabled = false,
    this.fplLeagueCode = '',
    this.highlightsEnabled = true,
    this.multiviewEnabled = true,
  });

  final Set<String> enabledSourceIds;
  final bool hideScores;
  final bool autoPlayBest;
  final bool forceTvLayout;

  /// Fantasy Premier League mini-league, enabled by the user in Settings.
  final bool fplEnabled;
  final String fplLeagueCode;

  /// Match highlights from hoofoot.net and timesoccertv.com.
  final bool highlightsEnabled;

  /// Multiview entry point in the top/bottom navigation bar.
  final bool multiviewEnabled;

  bool get hasFplLeague => fplEnabled && fplLeagueCode.trim().isNotEmpty;

  bool isEnabled(String sourceId) => enabledSourceIds.contains(sourceId);

  AppSettings copyWith({
    Set<String>? enabledSourceIds,
    bool? hideScores,
    bool? autoPlayBest,
    bool? forceTvLayout,
    bool? fplEnabled,
    String? fplLeagueCode,
    bool? highlightsEnabled,
    bool? multiviewEnabled,
  }) {
    return AppSettings(
      enabledSourceIds: enabledSourceIds ?? this.enabledSourceIds,
      hideScores: hideScores ?? this.hideScores,
      autoPlayBest: autoPlayBest ?? this.autoPlayBest,
      forceTvLayout: forceTvLayout ?? this.forceTvLayout,
      fplEnabled: fplEnabled ?? this.fplEnabled,
      fplLeagueCode: fplLeagueCode ?? this.fplLeagueCode,
      highlightsEnabled: highlightsEnabled ?? this.highlightsEnabled,
      multiviewEnabled: multiviewEnabled ?? this.multiviewEnabled,
    );
  }

  @override
  List<Object?> get props => [
    enabledSourceIds,
    hideScores,
    autoPlayBest,
    forceTvLayout,
    fplEnabled,
    fplLeagueCode,
    highlightsEnabled,
    multiviewEnabled,
  ];
}
