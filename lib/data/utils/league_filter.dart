import '../../core/constants/league_badges.dart';
import '../../core/utils/string_utils.dart';
import '../models/sport_event.dart';

/// Shared league/competition identity for the homepage filter.
abstract final class LeagueFilter {
  // Pure functions of (sport, league): memoised because cards and the
  // home feed recompute them on every rebuild/aggregation pass.
  static final Map<String, String> _labelCache = <String, String>{};
  static final Map<String, String> _keyCache = <String, String>{};

  static String _cacheKey(SportEvent event) =>
      '${event.sport}|${event.league ?? ''}';

  /// Human-readable competition name. Falls back to the sport when an
  /// upstream feed did not name a league.
  static String label(SportEvent event) {
    final cacheKey = _cacheKey(event);
    final cached = _labelCache[cacheKey];
    if (cached != null) return cached;
    final league = StringUtils.cleanFeedText(event.league);
    final value = league.isNotEmpty && league.toLowerCase() != 'null'
        ? league
        : event.sport;
    final result = canonical(value);
    if (_labelCache.length > 500) _labelCache.clear();
    _labelCache[cacheKey] = result;
    return result;
  }

  /// Providers name the same competition differently. Normalise to one
  /// display label so the home feed shows a single badge per league.
  static String canonical(String value) {
    final key = StringUtils.normalize(value);
    if (key.contains('la liga 2') || key.contains('laliga 2')) {
      return 'LaLiga 2';
    }
    if (key.contains('laliga') ||
        key.contains('la liga') ||
        key.contains('spanish league')) {
      return 'LaLiga';
    }
    // Only the English top flight is "the" Premier League. Country-prefixed
    // competitions such as Egyptian Premier League stay distinct.
    if (key == 'epl' || key == 'premier league') {
      return 'EPL';
    }
    if (key.contains('serie a')) return 'Serie A';
    if (key.contains('bundesliga')) return 'Bundesliga';
    if (key.contains('ligue 1') || key.contains('ligue one')) return 'Ligue 1';
    if (key.contains('liga portugal') || key.contains('primeira liga')) {
      return 'Liga Portugal';
    }
    if (key == 'nba') return 'NBA';
    if (key == 'nfl') return 'NFL';
    if (key == 'nhl') return 'NHL';
    if (key == 'mlb') return 'MLB';
    return value;
  }

  /// Stable key used for filtering and grouping, regardless of casing or
  /// decorations such as "HD", "FHD" or extra punctuation.
  static String key(SportEvent event) {
    final cacheKey = _cacheKey(event);
    final cached = _keyCache[cacheKey];
    if (cached != null) return cached;
    final result = StringUtils.normalize(label(event));
    if (_keyCache.length > 500) _keyCache.clear();
    _keyCache[cacheKey] = result;
    return result;
  }

  /// Best-effort logo URL for this event's competition.
  static final Map<String, String?> _logoCache = <String, String?>{};

  static String? logo(SportEvent event, {Map<String, String>? byLeague}) {
    if (byLeague != null) {
      return LeagueBadges.resolve(
        label(event),
        direct: event.leagueLogo,
        byLeague: byLeague,
      );
    }
    final name = label(event);
    final key = '$name|${event.leagueLogo ?? ''}';
    final cached = _logoCache[key];
    if (cached != null || _logoCache.containsKey(key)) return cached;
    final value = LeagueBadges.resolve(name, direct: event.leagueLogo);
    if (_logoCache.length > 500) _logoCache.clear();
    _logoCache[key] = value;
    return value;
  }

  static String? logoForName(String name, {Map<String, String>? byLeague}) =>
      LeagueBadges.resolve(name, byLeague: byLeague);

  /// True when a fixture kicks off on the given day (local time).
  static bool isToday(DateTime time, {DateTime? now}) {
    final today = (now ?? DateTime.now()).toLocal();
    final value = time.toLocal();
    return value.year == today.year &&
        value.month == today.month &&
        value.day == today.day;
  }

  /// Fixtures happening today — the only competitions that get a filter.
  static List<SportEvent> todays(
    Iterable<SportEvent> events, {
    DateTime? now,
  }) => events.where((event) => isToday(event.startTime, now: now)).toList();
}
