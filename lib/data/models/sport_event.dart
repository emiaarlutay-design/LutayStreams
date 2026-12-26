import 'package:equatable/equatable.dart';

import 'stream_source.dart';

enum EventStatus { live, upcoming, finished, unknown }

extension EventStatusX on EventStatus {
  String get label => switch (this) {
    EventStatus.live => 'LIVE',
    EventStatus.upcoming => 'UPCOMING',
    EventStatus.finished => 'FINAL',
    EventStatus.unknown => 'SCHEDULED',
  };

  int get sortOrder => switch (this) {
    EventStatus.live => 0,
    EventStatus.upcoming => 1,
    EventStatus.unknown => 2,
    EventStatus.finished => 3,
  };

  static EventStatus parse(String value) {
    // Use word-boundary matches so "benefit" doesn't become "finished" and
    // "inside" doesn't become "upcoming".
    final text = value.toLowerCase();
    if (_matches(text, 'live') || text == '1') return EventStatus.live;
    if (_matches(text, 'final') ||
        _matches(text, 'ended') ||
        _matches(text, 'ft') ||
        _matches(text, 'finished') ||
        text == 'a' ||
        text == 'f' ||
        text == 'l') {
      return EventStatus.finished;
    }
    if (_matches(text, 'ns') ||
        _matches(text, 'upcoming') ||
        _matches(text, 'scheduled')) {
      return EventStatus.upcoming;
    }
    return EventStatus.unknown;
  }

  static bool _matches(String text, String needle) {
    if (needle.isEmpty) return false;
    // Avoid substring matches: "benefit" shouldn't count as "ft".
    final re = RegExp(
      r'(^|[^a-z0-9_])' + RegExp.escape(needle) + r'([^a-z0-9_]|$)',
    );
    return re.hasMatch(text);
  }
}

enum SportType {
  football,
  americanFootball,
  cricket,
  basketball,
  motorsport,
  combat,
  tennis,
  rugby,
  baseball,
  hockey,
  other,
}

extension SportTypeX on SportType {
  String get label => switch (this) {
    SportType.football => 'Football / Soccer',
    SportType.americanFootball => 'American football',
    SportType.cricket => 'Cricket',
    SportType.basketball => 'Basketball',
    SportType.motorsport => 'Motorsport',
    SportType.combat => 'Combat',
    SportType.tennis => 'Tennis',
    SportType.rugby => 'Rugby',
    SportType.baseball => 'Baseball',
    SportType.hockey => 'Ice hockey',
    SportType.other => 'Other',
  };

  static SportType parse(String value) {
    final text = value.toLowerCase();

    // American football must be checked before generic "football" so NFL,
    // NCAAF and CFL never land in the soccer bucket.
    if (text.contains('american football') ||
        text.contains('nfl') ||
        text.contains('ncaaf') ||
        text.contains('college football') ||
        text.contains(' cfl') ||
        text.contains('ufl') ||
        text.contains('arena football') ||
        text.contains('super bowl')) {
      return SportType.americanFootball;
    }
    if (text.contains('football') ||
        text.contains('soccer') ||
        text.contains('epl') ||
        text.contains('ucl') ||
        text.contains('laliga') ||
        text.contains('serie')) {
      return SportType.football;
    }
    if (text.contains('cricket') ||
        text.contains('ipl') ||
        text.contains('wbbl')) {
      return SportType.cricket;
    }
    if (text.contains('basket') || text.contains('nba')) {
      return SportType.basketball;
    }
    if (text.contains('f1') ||
        text.contains('formula') ||
        text.contains('motogp') ||
        text.contains('nascar') ||
        text.contains('racing')) {
      return SportType.motorsport;
    }
    if (text.contains('ufc') ||
        text.contains('wwe') ||
        text.contains('box') ||
        text.contains('aew') ||
        text.contains('mma') ||
        text.contains('fight')) {
      return SportType.combat;
    }
    if (text.contains('tennis') ||
        text.contains('atp') ||
        text.contains('wta')) {
      return SportType.tennis;
    }
    if (text.contains('rugby')) return SportType.rugby;
    if (text.contains('baseball') || text.contains('mlb')) {
      return SportType.baseball;
    }
    if (text.contains('hockey') || text.contains('nhl')) {
      return SportType.hockey;
    }
    return SportType.other;
  }
}

/// The single canonical event model. Every provider is mapped into this.
class SportEvent extends Equatable {
  const SportEvent({
    required this.id,
    required this.title,
    required this.sport,
    required this.startTime,
    this.league,
    this.leagueLogo,
    this.homeTeam,
    this.awayTeam,
    this.homeLogo,
    this.awayLogo,
    this.homeScore,
    this.awayScore,
    this.endTime,
    this.status = EventStatus.unknown,
    this.thumbnail,
    this.venue,
    this.streams = const <StreamSource>[],
    this.sourceIds = const <String>[],
    this.step,
    this.sourceEventId,
  });

  final String id;
  final String title;
  final String sport;
  final String? league;
  final String? leagueLogo;
  final String? homeTeam;
  final String? awayTeam;
  final String? homeLogo;
  final String? awayLogo;
  final String? homeScore;
  final String? awayScore;
  final DateTime startTime;
  final DateTime? endTime;
  final EventStatus status;
  final String? thumbnail;
  final String? venue;
  final List<StreamSource> streams;
  final List<String> sourceIds;

  /// Legacy field kept for provider-specific notes.
  final String? step;

  /// Provider's own event id, used for lazy stream-detail resolution.
  final String? sourceEventId;

  SportType get sportType => SportTypeX.parse('$sport ${league ?? ''} $title');

  bool get isLive => status == EventStatus.live;

  bool get hasTeams => homeTeam != null && awayTeam != null;

  String get scoreLine =>
      hasTeams ? '${homeScore ?? '-'}  :  ${awayScore ?? '-'}' : '';

  Duration get countdown => startTime.difference(DateTime.now());

  List<StreamSource> playableStreams({required bool supportsWebView}) => streams
      .where((s) => s.canPlayOn(supportsWebView: supportsWebView))
      .toList();

  SportEvent mergeStreams(Iterable<StreamSource> additional) {
    final seen = streams.map((s) => s.id).toSet();
    final merged = <StreamSource>[...streams];
    for (final stream in additional) {
      if (!seen.contains(stream.id)) {
        merged.add(stream);
        seen.add(stream.id);
      }
    }
    return copyWith(streams: merged);
  }

  SportEvent copyWith({
    String? id,
    String? title,
    String? sport,
    String? league,
    String? leagueLogo,
    String? homeTeam,
    String? awayTeam,
    String? homeLogo,
    String? awayLogo,
    String? homeScore,
    String? awayScore,
    DateTime? startTime,
    DateTime? endTime,
    EventStatus? status,
    String? thumbnail,
    String? venue,
    List<StreamSource>? streams,
    List<String>? sourceIds,
    String? step,
    String? sourceEventId,
  }) {
    return SportEvent(
      id: id ?? this.id,
      title: title ?? this.title,
      sport: sport ?? this.sport,
      league: league ?? this.league,
      leagueLogo: leagueLogo ?? this.leagueLogo,
      homeTeam: homeTeam ?? this.homeTeam,
      awayTeam: awayTeam ?? this.awayTeam,
      homeLogo: homeLogo ?? this.homeLogo,
      awayLogo: awayLogo ?? this.awayLogo,
      homeScore: homeScore ?? this.homeScore,
      awayScore: awayScore ?? this.awayScore,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      status: status ?? this.status,
      thumbnail: thumbnail ?? this.thumbnail,
      venue: venue ?? this.venue,
      streams: streams ?? this.streams,
      sourceIds: sourceIds ?? this.sourceIds,
      step: step ?? this.step,
      sourceEventId: sourceEventId ?? this.sourceEventId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'sport': sport,
    'league': league,
    'leagueLogo': leagueLogo,
    'homeTeam': homeTeam,
    'awayTeam': awayTeam,
    'homeLogo': homeLogo,
    'awayLogo': awayLogo,
    'homeScore': homeScore,
    'awayScore': awayScore,
    'startTime': startTime.millisecondsSinceEpoch,
    'endTime': endTime?.millisecondsSinceEpoch,
    'status': status.name,
    'thumbnail': thumbnail,
    'venue': venue,
    'streams': streams.map((stream) => stream.toJson()).toList(),
    'sourceIds': sourceIds,
    'step': step,
    'sourceEventId': sourceEventId,
  };

  factory SportEvent.fromJson(Map<String, dynamic> json) => SportEvent(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? 'Event',
    sport: json['sport'] as String? ?? 'Sport',
    league: json['league'] as String?,
    leagueLogo: json['leagueLogo'] as String?,
    homeTeam: json['homeTeam'] as String?,
    awayTeam: json['awayTeam'] as String?,
    homeLogo: json['homeLogo'] as String?,
    awayLogo: json['awayLogo'] as String?,
    homeScore: json['homeScore'] as String?,
    awayScore: json['awayScore'] as String?,
    startTime: _dateTime(json['startTime']),
    endTime: json['endTime'] == null ? null : _dateTime(json['endTime']),
    status: _enum<EventStatus>(
      EventStatus.values,
      json['status'],
      EventStatus.unknown,
    ),
    thumbnail: json['thumbnail'] as String?,
    venue: json['venue'] as String?,
    streams:
        (json['streams'] as List?)
            ?.whereType<Map>()
            .map(
              (item) => StreamSource.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList() ??
        const <StreamSource>[],
    sourceIds:
        (json['sourceIds'] as List?)?.map((item) => item.toString()).toList() ??
        const <String>[],
    step: json['step'] as String?,
    sourceEventId: json['sourceEventId'] as String?,
  );

  static DateTime _dateTime(Object? raw) {
    if (raw == null) return DateTime.now();
    final millis = _millisOf(raw);
    return millis == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }

  /// Accepts epoch ms (num), ISO-8601 strings and similar.
  static int? _millisOf(Object? raw) {
    if (raw is num) return raw.isFinite ? raw.toInt() : null;
    final text = raw?.toString().trim();
    if (text == null || text.isEmpty) return null;
    final asNumber = int.tryParse(text) ?? double.tryParse(text)?.toInt();
    if (asNumber != null && asNumber > 0) return asNumber;
    final parsed = DateTime.tryParse(text);
    return parsed?.toUtc().millisecondsSinceEpoch;
  }

  static T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) {
    final name = raw?.toString();
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }

  @override
  List<Object?> get props => [
    id,
    title,
    startTime,
    status,
    homeScore,
    awayScore,
    streams.length,
  ];
}
