// Keyless Fantasy Premier League models.
//
// Shapes mirror `https://fantasy.premierleague.com/api/bootstrap-static/`,
// `/leagues-classic/{id}/standings/`, `/entry/{id}/event/{gw}/picks/`,
// `/event/{gw}/live/` and `/fixtures/`.

class FplGameweek {
  const FplGameweek({
    required this.id,
    required this.name,
    required this.isCurrent,
    required this.isNext,
    required this.finished,
    required this.deadline,
  });

  final int id;
  final String name;
  final bool isCurrent;
  final bool isNext;
  final bool finished;
  final DateTime? deadline;

  factory FplGameweek.fromJson(Map<String, dynamic> json) => FplGameweek(
    id: (json['id'] as num?)?.toInt() ?? 0,
    name: json['name']?.toString() ?? 'Gameweek',
    isCurrent: json['is_current'] == true,
    isNext: json['is_next'] == true,
    finished: json['finished'] == true,
    deadline: DateTime.tryParse(json['deadline_time']?.toString() ?? ''),
  );
}

class FplClub {
  const FplClub({
    required this.id,
    required this.code,
    required this.name,
    required this.shortName,
  });

  final int id;
  final int code;
  final String name;
  final String shortName;

  String get badgeUrl =>
      'https://resources.premierleague.com/premierleague/badges/t$code.png';

  factory FplClub.fromJson(Map<String, dynamic> json) => FplClub(
    id: (json['id'] as num?)?.toInt() ?? 0,
    code: (json['code'] as num?)?.toInt() ?? 0,
    name: json['name']?.toString() ?? '',
    shortName: json['short_name']?.toString() ?? '',
  );
}

class FplPosition {
  const FplPosition({
    required this.id,
    required this.name,
    required this.shortName,
  });

  final int id;
  final String name;
  final String shortName;

  factory FplPosition.fromJson(Map<String, dynamic> json) => FplPosition(
    id: (json['id'] as num?)?.toInt() ?? 0,
    name: json['singular_name']?.toString() ?? 'Player',
    shortName: json['singular_name_short']?.toString() ?? 'PLY',
  );
}

class FplPlayer {
  const FplPlayer({
    required this.id,
    required this.code,
    required this.webName,
    required this.fullName,
    required this.teamId,
    required this.teamCode,
    required this.positionId,
    required this.totalPoints,
    required this.eventPoints,
    required this.minutes,
    required this.price,
    required this.news,
    required this.status,
  });

  final int id;
  final int code;
  final String webName;
  final String fullName;
  final int teamId;
  final int teamCode;
  final int positionId;
  final int totalPoints;
  final int eventPoints;
  final int minutes;
  final int price;
  final String news;
  final String status;

  String get photoUrl =>
      'https://resources.premierleague.com/premierleague/photos/players/'
      '110x140/p$code.png';

  String get clubBadgeUrl =>
      'https://resources.premierleague.com/premierleague/badges/t$teamCode.png';

  factory FplPlayer.fromJson(Map<String, dynamic> json) => FplPlayer(
    id: (json['id'] as num?)?.toInt() ?? 0,
    code: (json['code'] as num?)?.toInt() ?? 0,
    webName: json['web_name']?.toString() ?? '',
    fullName: '${json['first_name'] ?? ''} ${json['second_name'] ?? ''}'.trim(),
    teamId: (json['team'] as num?)?.toInt() ?? 0,
    teamCode: (json['team_code'] as num?)?.toInt() ?? 0,
    positionId: (json['element_type'] as num?)?.toInt() ?? 0,
    totalPoints: (json['total_points'] as num?)?.toInt() ?? 0,
    eventPoints: (json['event_points'] as num?)?.toInt() ?? 0,
    minutes: (json['minutes'] as num?)?.toInt() ?? 0,
    price: (json['now_cost'] as num?)?.toInt() ?? 0,
    news: json['news']?.toString() ?? '',
    status: json['status']?.toString() ?? '',
  );
}

class FplFixture {
  const FplFixture({
    required this.id,
    required this.event,
    required this.homeTeamId,
    required this.awayTeamId,
    required this.homeScore,
    required this.awayScore,
    required this.finished,
    required this.started,
    required this.kickoff,
  });

  final int id;
  final int event;
  final int homeTeamId;
  final int awayTeamId;
  final int? homeScore;
  final int? awayScore;
  final bool finished;
  final bool started;
  final DateTime? kickoff;

  bool involves(int teamId) => homeTeamId == teamId || awayTeamId == teamId;

  factory FplFixture.fromJson(Map<String, dynamic> json) => FplFixture(
    id: (json['id'] as num?)?.toInt() ?? 0,
    event: (json['event'] as num?)?.toInt() ?? 0,
    homeTeamId: (json['team_h'] as num?)?.toInt() ?? 0,
    awayTeamId: (json['team_a'] as num?)?.toInt() ?? 0,
    homeScore: (json['team_h_score'] as num?)?.toInt(),
    awayScore: (json['team_a_score'] as num?)?.toInt(),
    finished: json['finished'] == true,
    started: json['started'] == true,
    kickoff: DateTime.tryParse(json['kickoff_time']?.toString() ?? ''),
  );
}

class FplLeague {
  const FplLeague({required this.id, required this.name});

  final int id;
  final String name;

  factory FplLeague.fromJson(Map<String, dynamic> json) => FplLeague(
    id: (json['id'] as num?)?.toInt() ?? 0,
    name: json['name']?.toString() ?? 'Mini-league',
  );
}

class FplStanding {
  const FplStanding({
    required this.entryId,
    required this.entryName,
    required this.playerName,
    required this.rank,
    required this.lastRank,
    required this.total,
    required this.eventTotal,
    required this.badgeUrl,
  });

  final int entryId;
  final String entryName;
  final String playerName;
  final int rank;
  final int lastRank;
  final int total;
  final int eventTotal;
  final String? badgeUrl;

  /// Positive when the manager climbed the table this gameweek.
  int get movement => lastRank - rank;

  factory FplStanding.fromJson(Map<String, dynamic> json) => FplStanding(
    entryId: (json['entry'] as num?)?.toInt() ?? 0,
    entryName: json['entry_name']?.toString() ?? '',
    playerName: json['player_name']?.toString() ?? '',
    rank: (json['rank'] as num?)?.toInt() ?? 0,
    lastRank: (json['last_rank'] as num?)?.toInt() ?? 0,
    total: (json['total'] as num?)?.toInt() ?? 0,
    eventTotal: (json['event_total'] as num?)?.toInt() ?? 0,
    badgeUrl: json['club_badge_src']?.toString(),
  );
}

class FplSquadPlayer {
  const FplSquadPlayer({
    required this.player,
    required this.points,
    required this.minutes,
    required this.played,
    required this.positionShort,
    required this.clubShort,
    required this.pickPosition,
    required this.isCaptain,
    required this.isViceCaptain,
    required this.multiplier,
    required this.opponentShort,
    required this.fixtureFinished,
    required this.isHome,
  });

  final FplPlayer player;
  final int points;
  final int minutes;
  final bool played;
  final String positionShort;
  final String? clubShort;

  /// 1-11 are the starting XI; 12-15 are the bench.
  final int pickPosition;

  bool get isBench => pickPosition >= 12;

  final bool isCaptain;
  final bool isViceCaptain;
  final int multiplier;
  final String? opponentShort;
  final bool fixtureFinished;
  final bool isHome;

  String get fixtureLabel {
    final opponent = opponentShort;
    if (opponent == null || opponent.isEmpty) return 'No fixture';
    if (fixtureFinished) return '${isHome ? 'vs' : 'at'} $opponent · FT';
    return played
        ? '${isHome ? 'vs' : 'at'} $opponent · played'
        : 'vs $opponent';
  }
}

class FplStandingsPage {
  const FplStandingsPage({required this.league, required this.standings});

  final FplLeague league;
  final List<FplStanding> standings;
}
