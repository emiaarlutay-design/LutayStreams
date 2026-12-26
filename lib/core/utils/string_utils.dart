import 'package:intl/intl.dart';

/// Normalisation helpers shared by the event aggregator and channel matcher.
abstract final class StringUtils {
  static final RegExp _nonAlphaNumeric = RegExp(r'[^a-z0-9]+');
  static final RegExp _noiseWords = RegExp(
    r'\b(hd|fhd|uhd|4k|sd|live|tv|channel|sports?|extra|alt|backup|'
    r'24/?7|en|eng|english|hdmi)\b',
    caseSensitive: false,
  );

  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _htmlTags = RegExp(r'<[^>]+>');
  static final RegExp _htmlEntities = RegExp(r'&(?:nbsp|amp|quot|#39|lt|gt);');
  static final RegExp _leadingTime = RegExp(r'^\s*\d{1,2}:\d{2}\s*');
  static final RegExp _trailingChannel = RegExp(
    r'\s*-{2,}\s*CH\s*\d+\s*$',
    caseSensitive: false,
  );

  static String normalize(String input) {
    var value = input.toLowerCase();
    value = value.replaceAll(_noiseWords, ' ');
    value = value.replaceAll(_nonAlphaNumeric, ' ');
    return value.trim().replaceAll(_whitespace, ' ');
  }

  static List<String> tokens(String input) =>
      normalize(input)
          .split(' ')
          .where((token) => token.length > 1)
          .toList(growable: false);

  /// Levenshtein-based similarity in the range 0..1. Cheap enough for the
  /// few hundred channels we match, and avoids a dependency.
  static double similarity(String a, String b) {
    if (a == b) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final previous = List<int>.generate(b.length + 1, (i) => i);
    final current = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      current[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        current[j] = [
          current[j - 1] + 1,
          previous[j] + 1,
          previous[j - 1] + cost,
        ].reduce((x, y) => x < y ? x : y);
      }
      for (var j = 0; j <= b.length; j++) {
        previous[j] = current[j];
      }
    }
    final maxLength = a.length > b.length ? a.length : b.length;
    return 1 - (previous[b.length] / maxLength);
  }

  /// Characters that feed providers sprinkle into titles: flags, sport
  /// pictographs, variation selectors and tag sequences.
  static String _stripDecorations(String text) => String.fromCharCodes(
    text.runes.where(
      (rune) =>
          !(rune >= 0x1F1E6 && rune <= 0x1F1FF) &&
          !(rune >= 0xE0020 && rune <= 0xE007F) &&
          !(rune >= 0x1F300 && rune <= 0x1FAFF) &&
          !(rune >= 0x2600 && rune <= 0x27BF) &&
          rune != 0xFE0F &&
          rune != 0x200D &&
          !(rune >= 0x24B6 && rune <= 0x24E9),
    ),
  );

  /// Makes a raw feed string safe to display and to compare for dedupe.
  static String cleanFeedText(String? value) {
    var text = (value ?? '').replaceAll(_htmlTags, ' ');
    text = text.replaceAll(_htmlEntities, ' ');
    text = _stripDecorations(text);
    text = text.replaceAll(_leadingTime, '');
    text = text.replaceAll(_trailingChannel, '');
    return text.replaceAll(_whitespace, ' ').trim();
  }

  static final RegExp _dateOnly = RegExp(
    r'^\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4}$'
    r'|^\d{1,2}\s+[A-Za-z]{3,9}\s*[-–]\s*\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4}$'
    r'|^\d{4}-\d{2}-\d{2}|^\d{1,2}/\d{1,2}/\d{4}',
  );
  static final RegExp _competitionWords = RegExp(
    r'\b(world cup|championship|league|cup|grand prix|qualifying|practice|'
    r'simulcast|matchday|quarter[- ]?final|semi[- ]?final|final|trophy|'
    r'fight live|track build)\b',
    caseSensitive: false,
  );

  /// Rejects values that are dates, venues, competition labels or placeholders
  /// rather than an actual team name.
  static bool isPlausibleTeam(String? value) {
    final text = cleanFeedText(value);
    if (text.isEmpty || text.length > 60) return false;
    if (const <String>{
      'tbd',
      'null',
      '?',
      '-',
      'none',
    }.contains(text.toLowerCase())) {
      return false;
    }
    if (!RegExp(r'[A-Za-z]').hasMatch(text)) return false;
    if (text.contains('|') || text.contains(' : ')) return false;
    if (_dateOnly.hasMatch(text)) return false;
    if (_competitionWords.hasMatch(text)) return false;
    // Bare competition abbreviations are not team names ("UAE" is a team).
    if (const <String>{
      'NBA',
      'UCL',
      'NFL',
      'MLB',
      'NHL',
      'FIFA',
      'UEFA',
      'ATP',
      'WTA',
      'EPL',
      'UFC',
      'WWE',
      'F1',
      'MOTOGP',
    }.contains(text.toUpperCase())) {
      return false;
    }
    if (text.split(' ').length > 6) return false;
    return true;
  }

  /// Best-effort participant extraction for feeds that only provide a title.
  static (String?, String?) teamsFromTitle(String title) {
    var text = cleanFeedText(title);
    // Venue/date tails are appended with a pipe by several schedule feeds.
    if (text.contains('|')) text = text.split('|').first.trim();

    // "NBA : Team A vs Team B" — strip the competition prefix only when a
    // fixture follows the colon.
    final colon = RegExp(r'^([^:]{1,80}?)\s*:\s*(.+)$').firstMatch(text);
    if (colon != null) {
      final rest = colon.group(2)!;
      if (RegExp(r'\s(?:vs\.?|at|@)\s', caseSensitive: false).hasMatch(rest)) {
        text = rest.trim();
      }
    }

    final explicit = <RegExp>[
      RegExp(r'\s+vs\.?\s+', caseSensitive: false),
      RegExp(r'\s+at\s+', caseSensitive: false),
      RegExp(r'\s+@\s+'),
    ];
    for (final separator in explicit) {
      final match = separator.firstMatch(text);
      if (match == null || match.start <= 0) continue;
      final home = _cleanTeam(text.substring(0, match.start));
      final away = _cleanTeam(text.substring(match.end));
      if (isPlausibleTeam(home) && isPlausibleTeam(away)) {
        return (home, away);
      }
    }

    // Generic dashes are a last resort — they also separate dates and rounds.
    for (final separator in <RegExp>[
      RegExp(r'\s+-\s+'),
      RegExp(r'\s+[–—]\s+'),
    ]) {
      final match = separator.firstMatch(text);
      if (match == null || match.start <= 0) continue;
      final home = _cleanTeam(text.substring(0, match.start));
      final away = _cleanTeam(text.substring(match.end));
      if (isPlausibleTeam(home) && isPlausibleTeam(away)) return (home, away);
    }
    return (null, null);
  }

  static String _cleanTeam(String value) =>
      cleanFeedText(value)
          .replaceFirst(RegExp(r'\s+Fight live.*$', caseSensitive: false), '')
          .replaceFirst(RegExp(r',\s*[A-Za-z]+\s+\d{1,2},?\s+\d{4}.*$'), '')
          .replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '')
          .trim();

  /// Compact duration for countdowns and "started X ago" labels.
  static String compactDuration(Duration duration) {
    final seconds = duration.inSeconds.abs();
    final minutes = seconds ~/ 60;
    final hours = minutes ~/ 60;
    final days = hours ~/ 24;
    if (days > 0) return '${days}d ${hours % 24}h';
    if (hours > 0) return '${hours}h ${minutes % 60}m';
    if (minutes > 0) return '${minutes}m';
    return '${seconds}s';
  }

  static String formatTime(DateTime time) =>
      DateFormat.jm().format(time.toLocal());

  static String formatDate(DateTime time) =>
      DateFormat('EEE, d MMM').format(time.toLocal());

  static String twoDigits(int value) => value.toString().padLeft(2, '0');
}
