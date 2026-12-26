import '../utils/string_utils.dart';

/// League badges bundled with the app (TheSportsDB + ESPN public logos).
/// Local assets are used so logos never disappear when a remote host blocks
/// the device. Keys are matched as substrings; specific names come first.
abstract final class LeagueBadges {
  static const String _dir = 'asset:assets/leagues/';

  static const Map<String, String> byKeyword = <String, String>{
    // Specific competitions must precede generic keywords.
    'afc champions': '${_dir}afc_champions.png',
    'uefa champions': '${_dir}ucl.png',
    'champions league': '${_dir}ucl.png',
    'ucl': '${_dir}ucl.png',
    'europa league': '${_dir}europa_league.png',
    'brazilian serie a': '${_dir}brazilian_serie_a.png',
    'indian premier league': '${_dir}t20i.png',
    'international league t20': '${_dir}ilt20.png',
    'world test championship': '${_dir}test_championship.png',
    'twenty20 international': '${_dir}t20i.png',
    'premier league': '${_dir}premier_league.png',
    'epl': '${_dir}premier_league.png',
    'scottish premiership': '${_dir}scottish_premiership.png',
    'efl championship': '${_dir}efl_championship.png',
    'english league championship': '${_dir}efl_championship.png',
    'league one': '${_dir}efl_league_one.png',
    'league two': '${_dir}efl_league_two.png',
    'la liga': '${_dir}la_liga.png',
    'laliga': '${_dir}la_liga.png',
    'serie a': '${_dir}serie_a.png',
    'bundesliga': '${_dir}bundesliga.png',
    'ligue 1': '${_dir}ligue_1.png',
    'eredivisie': '${_dir}eredivisie.png',
    'super lig': '${_dir}super_lig.png',
    'belgian pro league': '${_dir}belgian_pro_league.png',
    'pro league belgium': '${_dir}belgian_pro_league.png',
    'indian super league': '${_dir}indian_super_league.png',
    'mls': '${_dir}mls.png',
    'euroleague': '${_dir}euroleague.png',
    'nfl': '${_dir}nfl.png',
    'nba': '${_dir}nba.png',
    'mlb': '${_dir}mlb.png',
    'nhl': '${_dir}nhl.png',
    'ufc': '${_dir}ufc.png',
    'wwe': '${_dir}wwe.png',
    'ncaa': '${_dir}ncaa_football.png',
    'college football': '${_dir}ncaa_football.png',
    'tennis': '${_dir}atp.png',
    'atp': '${_dir}atp.png',
    'wta': '${_dir}atp.png',
    'cricket': '${_dir}t20i.png',
    'russian vhl': '${_dir}vhl.png',
    'russian khl': '${_dir}khl.png',
    'swedish allsvenskan': '${_dir}allsvenskan.png',
  };

  /// True when "Premier League" is prefixed by another country, e.g.
  /// "Egyptian Premier League" — that is not the English EPL.
  static bool _isForeignPremierLeague(String text) {
    final index = text.indexOf('premier league');
    if (index < 0) return false;
    final tokens = text
        .substring(0, index)
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty && token != 'the')
        .toList();
    if (tokens.isEmpty) return false;
    return !tokens.every((token) => token == 'english' || token == 'england');
  }

  static final Map<String, String?> _badgeCache = <String, String?>{};
  static final Map<String, int> _popularityCache = <String, int>{};

  static String? forLeague(String league) {
    final cached = _badgeCache[league];
    if (cached != null || _badgeCache.containsKey(league)) return cached;
    final text = league.toLowerCase().trim();
    String? result;
    for (final entry in byKeyword.entries) {
      if (entry.key == 'premier league' && _isForeignPremierLeague(text)) {
        continue;
      }
      if (text.contains(entry.key)) {
        result = entry.value;
        break;
      }
    }
    if (_badgeCache.length > 500) _badgeCache.clear();
    _badgeCache[league] = result;
    return result;
  }

  /// Marquee competitions. Earlier entries rank higher. Specific names must
  /// come before generic ones ("Indian Premier League" before "Premier
  /// League", "UCL" before the word "Champions League" is not needed here).
  static const List<String> _marquee = <String>[
    'uefa champions league',
    'champions league',
    'ucl',
    'indian premier league',
    'ipl',
    'english premier league',
    'premier league',
    'epl',
    'nba',
    'nfl',
    'mlb',
    'nhl',
    'cricket',
    'tennis',
    'ufc',
    'wwe',
    'la liga',
    'laliga',
    'serie a',
    'bundesliga',
    'world cup',
    'formula 1',
    'f1',
    'motogp',
  ];

  /// Well-known but second tier competitions.
  static const List<String> _secondary = <String>[
    'ligue 1',
    'eredivisie',
    'super lig',
    'international league t20',
    'asia cup',
    'world test championship',
    'atp',
    'wta',
  ];

  /// Higher is more popular. Generic "Premier League" only matches the
  /// English competition; country-prefixed ones rank last.
  static int popularity(String league) {
    final cached = _popularityCache[league];
    if (cached != null) return cached;

    final text = league.toLowerCase().trim();
    var result = 0;
    final foreignPl = _isForeignPremierLeague(text);
    for (var i = 0; i < _marquee.length; i++) {
      final key = _marquee[i];
      if (!text.contains(key)) continue;
      result = (key == 'premier league' && foreignPl) ? 0 : 100 - i;
      if (_popularityCache.length > 500) _popularityCache.clear();
      _popularityCache[league] = result;
      return result;
    }
    for (var i = 0; i < _secondary.length; i++) {
      if (text.contains(_secondary[i])) {
        result = 50 - i;
        _popularityCache[league] = result;
        return result;
      }
    }
    result = foreignPl ? 0 : (forLeague(league) != null ? 10 : 0);
    if (_popularityCache.length > 500) _popularityCache.clear();
    _popularityCache[league] = result;
    return result;
  }

  /// Tokens that carry no identity on their own — "Premier League" must not
  /// be fuzzy-matched to "Egyptian Premier League".
  static const Set<String> _weakTokens = <String>{
    'league',
    'cup',
    'championship',
    'division',
    'tour',
    'series',
    'international',
    'world',
    'premier',
    'the',
    'of',
    'and',
  };

  static Set<String> _strongTokens(String text) =>
      StringUtils.tokens(text)
          .where((word) => word.length >= 3 && !_weakTokens.contains(word))
          .toSet();

  /// Finds a badge for any competition name: curated keyword first, then a
  /// badge carried by the event itself, then a token-overlap match against
  /// badges known from other sources ("EPL" vs "Premier League", etc.).
  /// Remote URLs and bundled `asset:` paths are both valid logo sources.
  static bool isImageSource(String? source) {
    final text = source?.trim() ?? '';
    return text.startsWith('http') || text.startsWith('asset:');
  }

  static String? resolve(
    String league, {
    String? direct,
    Map<String, String>? byLeague,
  }) {
    final curated = forLeague(league);
    if (curated != null) return curated;
    if (isImageSource(direct)) return direct;

    if (byLeague != null) {
      final wanted = _strongTokens(league);
      if (wanted.isNotEmpty) {
        for (final entry in byLeague.entries) {
          if (_strongTokens(entry.key).intersection(wanted).isNotEmpty) {
            return entry.value;
          }
        }
      }
    }
    return null;
  }
}
