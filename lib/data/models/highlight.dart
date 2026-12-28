import 'package:equatable/equatable.dart';

enum HighlightProvider { timesoccertv, soccerhighlightshd }

/// One provider's version of a match recap. Playback URLs are resolved lazily
/// at play time because these hosts use short-lived tokens.
class HighlightSource extends Equatable {
  const HighlightSource({
    required this.provider,
    required this.sourceUrl,
    required this.detailUrl,
    this.thumbnail,
    this.publishedAt,
  });

  final HighlightProvider provider;
  final String sourceUrl;
  final String detailUrl;
  final String? thumbnail;
  final DateTime? publishedAt;

  String get label => switch (provider) {
    HighlightProvider.timesoccertv => 'Time Soccer TV',
    HighlightProvider.soccerhighlightshd => 'SoccerHighlightsHD',
  };

  String get shortLabel => switch (provider) {
    HighlightProvider.timesoccertv => 'TSTV',
    HighlightProvider.soccerhighlightshd => 'SHD',
  };

  @override
  List<Object?> get props => [
    provider,
    sourceUrl,
    detailUrl,
    thumbnail,
    publishedAt,
  ];
}

/// A match recap, with every provider that has a version of it combined into
/// one card. [thumbnail] prefers the first available image.
class HighlightItem extends Equatable {
  const HighlightItem({
    required this.id,
    required this.title,
    required this.sources,
    this.league,
    this.thumbnail,
    this.publishedAt,
  });

  final String id;
  final String title;
  final List<HighlightSource> sources;
  final String? league;
  final String? thumbnail;
  final DateTime? publishedAt;

  HighlightSource get preferredSource => sources.first;
  bool get hasMultipleSources => sources.length > 1;

  @override
  List<Object?> get props => [
    id,
    title,
    sources,
    league,
    thumbnail,
    publishedAt,
  ];
}
