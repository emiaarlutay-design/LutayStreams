import '../../core/utils/string_utils.dart';
import '../../data/models/iptv_channel.dart';
import '../../data/models/sport_event.dart';

class ChannelMatch {
  const ChannelMatch(this.channel, this.score);

  final IptvChannel channel;
  final double score;
}

/// Deterministic "which of my channels are showing this game" matcher.
///
/// A generic sports channel (ESPN, Golf Channel, a different NBA fixture) must
/// never match a cricket fixture just because it shares a word like "United".
/// We therefore require participants from BOTH sides, using distinct tokens.
abstract final class ChannelMatcherService {
  static const Set<String> _stopWords = <String>{
    'united',
    'states',
    'state',
    'city',
    'fc',
    'afc',
    'club',
    'the',
    'and',
    'of',
    'international',
    'national',
    'hd',
    'fhd',
    'uhd',
    'sd',
    'live',
    'sports',
    'sport',
    'channel',
    'tv',
    'en',
    'eng',
    'english',
    'men',
    'women',
    'team',
    'world',
    'series',
    'cup',
    'league',
  };

  static List<ChannelMatch> match(
    SportEvent event,
    List<IptvChannel> channels, {
    int limit = 8,
  }) {
    final home = _tokens(event.homeTeam);
    final away = _tokens(event.awayTeam);
    if (home.isEmpty && away.isEmpty) return const <ChannelMatch>[];

    final league = _tokens(event.league);
    final matches = <ChannelMatch>[];

    for (final channel in channels) {
      final name = _tokens(channel.name);
      if (name.isEmpty) continue;

      double score;
      if (home.isNotEmpty && away.isNotEmpty) {
        final homeHits = _hits(home, name);
        final awayHits = _hits(away, name);
        // Both teams must be identifiable — this is the core anti-false-positive rule.
        if (homeHits == 0 || awayHits == 0) continue;
        score = 100 + homeHits * 20 + awayHits * 20;
      } else {
        final teamTokens = home.isNotEmpty ? home : away;
        final hits = _hits(teamTokens, name);
        if (hits < (teamTokens.length >= 2 ? 2 : 1)) continue;
        score = 70 + hits * 20;
      }

      if (league.isNotEmpty && league.any(name.contains)) score += 10;
      matches.add(ChannelMatch(channel, score));
    }

    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches.take(limit).toList(growable: false);
  }

  static Set<String> _tokens(String? value) =>
      StringUtils.tokens(value ?? '')
          .where((token) => token.length >= 3 && !_stopWords.contains(token))
          .toSet();

  static int _hits(Set<String> needed, Set<String> available) {
    var hits = 0;
    for (final token in needed) {
      if (available.contains(token)) {
        hits++;
      } else if (token.length >= 5 &&
          available.any(
            (other) => StringUtils.similarity(other, token) >= 0.9,
          )) {
        hits++;
      }
    }
    return hits;
  }
}
