import 'package:intl/intl.dart';

import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';
import '../../core/utils/string_utils.dart';

/// Deduplicates provider results and produces one calm, ranked feed.
abstract final class EventAggregationService {
  static List<SportEvent> aggregate(Iterable<SportEvent> input) {
    final now = DateTime.now();
    final grouped = <String, SportEvent>{};
    // Channel-only rows (some IPTV feeds) have no teams. Keep them
    // aside and attach them to fixtures in the same window instead of losing
    // their streams entirely.
    final channelRows = <SportEvent>[];

    // League badges come from TheSportsDB; share them with every provider's
    // events for that league so the picker can show real logos.
    final logoByLeague = <String, String>{};
    for (final source in input) {
      if (source.league != null && source.leagueLogo != null) {
        logoByLeague.putIfAbsent(source.league!, () => source.leagueLogo!);
      }
    }

    for (final rawEvent in input) {
      // Sports app only: no 24/7 channels or generic live-channel rows.
      if (_isAlwaysOnChannel(rawEvent)) continue;
      // "Darts vs Darts" / "Snooker vs Snooker" are channel rows, not fixtures.
      if (_isGenericSelfMatch(rawEvent)) continue;

      var event = rawEvent;
      final cleanTitle = StringUtils.cleanFeedText(event.title);
      final cleanLeague = event.league == null
          ? null
          : StringUtils.cleanFeedText(event.league);
      event = event.copyWith(title: cleanTitle, league: cleanLeague);
      final home = _realTeam(event.homeTeam);
      final away = _realTeam(event.awayTeam);
      if (home == null || away == null) {
        final teams = StringUtils.teamsFromTitle(event.title);
        event = event.copyWith(
          homeTeam: home ?? teams.$1,
          awayTeam: away ?? teams.$2,
        );
      }
      // A card with two "TBD" rows is not useful — drop it. Channel rows are
      // kept separately so their streams can join a real fixture below.
      if (_realTeam(event.homeTeam) == null ||
          _realTeam(event.awayTeam) == null) {
        channelRows.add(event);
        continue;
      }
      if (event.leagueLogo == null &&
          event.league != null &&
          logoByLeague.containsKey(event.league)) {
        event = event.copyWith(leagueLogo: logoByLeague[event.league]);
      }
      // A provider's "live" flag can be stale. Derive the status from the
      // fixture's actual kickoff / end time instead.
      event = event.copyWith(status: _effectiveStatus(event, now));

      final key = _key(event);
      final existing = grouped[key];
      if (existing == null) {
        grouped[key] = event;
        continue;
      }
      grouped[key] = _merge(existing, event, now: now);
    }

    // Second pass: providers name the same fixture differently ("India A vs
    // UAE" vs "India A vs United Arab Emirates"). Merge those too so every
    // source for a match appears on one detail page.
    // Index candidates by shared words, teams and neighbouring hours instead
    // of comparing every fixture with every other fixture.
    final combined = <SportEvent>[];
    final byKey = <String, Set<int>>{};
    final keysByIndex = <int, Set<String>>{};
    // Token/team sets per combined entry, computed once and reused for
    // every comparison (a merge keeps the `a` side's title/teams, so the
    // cached sets stay valid after merging into that index).
    final wordsByIndex = <int, Set<String>>{};
    final teamsByIndex = <int, Set<String>>{};
    var nextIndex = 0;
    for (final event in grouped.values) {
      final keys = _signatureKeys(event);
      final eventWords = <String>{
        for (final key in keys)
          if (key.startsWith('w:')) key.substring(2),
      };
      final eventTeams = <String>{
        for (final key in keys)
          if (key.startsWith('t:')) key.substring(2),
      };
      final candidates = <int>{};
      for (final key in keys) {
        candidates.addAll(byKey[key] ?? const <int>{});
      }
      int? match;
      for (final index in candidates) {
        if (_sameFixture(
          combined[index],
          event,
          aWords: wordsByIndex[index],
          bWords: eventWords,
          aTeams: teamsByIndex[index],
          bTeams: eventTeams,
        )) {
          match = index;
          break;
        }
      }
      if (match != null) {
        combined[match] = _merge(combined[match], event, now: now);
        final merged = <String>{
          ...keysByIndex[match]!,
          ..._signatureKeys(combined[match]),
        };
        keysByIndex[match] = merged;
        for (final key in merged) {
          byKey.putIfAbsent(key, () => <int>{}).add(match);
        }
      } else {
        final index = nextIndex++;
        combined.add(event);
        keysByIndex[index] = keys;
        wordsByIndex[index] = eventWords;
        teamsByIndex[index] = eventTeams;
        for (final key in keys) {
          byKey.putIfAbsent(key, () => <int>{}).add(index);
        }
      }
    }

    // Attach channel-only rows to a fixture in the same time window so a
    // provider that publishes channels rather than teams still contributes
    // sources to the match card.
    for (final channel in channelRows) {
      for (var i = 0; i < combined.length; i++) {
        final candidate = combined[i];
        final minutes = candidate.startTime
            .difference(channel.startTime)
            .inMinutes
            .abs();
        if (minutes > 120) continue;
        final sameSport = candidate.sport == channel.sport;
        final sameLeague =
            candidate.league != null && candidate.league == channel.league;
        if (!sameSport && !sameLeague) continue;
        combined[i] = _merge(candidate, channel, now: now);
        break;
      }
    }

    final events = [
      for (final event in combined)
        event.copyWith(status: _effectiveStatus(event, now)),
    ];
    events.sort((a, b) {
      final statusCompare = a.status.sortOrder.compareTo(b.status.sortOrder);
      if (statusCompare != 0) return statusCompare;
      return a.startTime.compareTo(b.startTime);
    });
    return events;
  }

  static List<StreamSource> rankStreams(Iterable<StreamSource> input) {
    // Providers often publish the same feed several times under different
    // source ids. Collapse by playback identity before ranking so a match
    // shows one row per distinct server.
    final seen = <String>{};
    final streams = <StreamSource>[];
    for (final stream in input) {
      final identity = '${stream.providerId}|${stream.url}|${stream.name}';
      if (seen.add(identity)) streams.add(stream);
    }
    // Score once per stream instead of twice per comparison.
    final scored = <({int score, StreamSource stream})>[
      for (final stream in streams) (score: _score(stream), stream: stream),
    ];
    scored.sort((a, b) => b.score.compareTo(a.score));
    return [for (final item in scored) item.stream];
  }

  /// Provider order within the same quality tier (highest first). Quality
  /// still dominates (FHD beats HD beats SD); this only breaks ties between
  /// comparable feeds — e.g. a SKTech HD outranks a DamiTV HD, whose relayed
  /// segments are the least reliable of the majors.
  static const Map<String, int> _providerPriorities = <String, int>{
    'sportzx': 120,
    'dudetv': 110,
    'sktech': 100,
    'livxow': 90,
    'crexify': 85,
    'playfy': 80,
    'playztv': 70,
    'cricify': 65,
    'sportzx2': 50,
    'geesports': 40,
    'aksports': 35,
    'ak47': 30,
  };

  static int _score(StreamSource source) {
    var score =
        source.quality.rank +
        (_providerPriorities[source.providerId] ?? source.providerPriority);
    if (source.isIptv) score += 20;
    // Embeds are now listed and resolved on open, so only a small nudge is
    // needed instead of burying them below every direct source.
    if (source.isEmbed) score -= 5;
    if ((source.requiresDrm && !source.hasClearKey) ||
        !source.isSupportedOnDevice) {
      score -= 1000;
    }
    return score;
  }

  static String? _realTeam(String? value) {
    if (!StringUtils.isPlausibleTeam(value)) return null;
    return StringUtils.cleanFeedText(value);
  }

  static final DateFormat _hourKeyFormat = DateFormat('yyyyMMddHH');

  static Set<String> _signatureKeys(SportEvent event) {
    final utc = event.startTime.toUtc();
    return <String>{
      for (final word in StringUtils.tokens(
        event.title,
      ).where((w) => w.length >= 3))
        'w:$word',
      if (event.homeTeam != null) 't:${_canonTeam(event.homeTeam!)}',
      if (event.awayTeam != null) 't:${_canonTeam(event.awayTeam!)}',
      'h:${_hourKeyFormat.format(utc)}',
      'h:${_hourKeyFormat.format(utc.add(const Duration(hours: 1)))}',
      'h:${_hourKeyFormat.format(utc.subtract(const Duration(hours: 1)))}',
    };
  }

  static bool _sameFixture(
    SportEvent a,
    SportEvent b, {
    Set<String>? aWords,
    Set<String>? bWords,
    Set<String>? aTeams,
    Set<String>? bTeams,
  }) {
    final difference = a.startTime.difference(b.startTime).inMinutes.abs();

    aWords ??= StringUtils.tokens(a.title)
        .where((word) => word.length >= 3)
        .toSet();
    bWords ??= StringUtils.tokens(b.title)
        .where((word) => word.length >= 3)
        .toSet();
    if (difference <= 360 && aWords.intersection(bWords).length >= 2) {
      return true;
    }

    // Same teams within a wide window = same fixture. A tight window here
    // hides every provider whose kickoff estimate differs by a few hours.
    if (difference > 360) return false;
    aTeams ??= <String>{
      if (a.homeTeam != null) _canonTeam(a.homeTeam!),
      if (a.awayTeam != null) _canonTeam(a.awayTeam!),
    };
    bTeams ??= <String>{
      if (b.homeTeam != null) _canonTeam(b.homeTeam!),
      if (b.awayTeam != null) _canonTeam(b.awayTeam!),
    };
    final overlap = aTeams.intersection(bTeams).length;
    // Sharing one team is not enough: "Arsenal vs Chelsea" and
    // "Arsenal vs Liverpool" are different fixtures.
    return overlap >= 2 ||
        (overlap == 1 && (aTeams.length == 1 || bTeams.length == 1));
  }

  static bool _isGenericSelfMatch(SportEvent event) {
    final home = event.homeTeam;
    final away = event.awayTeam;
    if (home == null || away == null) return false;
    final a = _canonTeam(home);
    if (a != _canonTeam(away)) return false;
    const generic = <String>{
      'darts',
      'snooker',
      'live',
      'stream',
      'match',
      'football',
      'basketball',
      'cricket',
      'tennis',
      'hockey',
    };
    return generic.contains(a);
  }

  static bool _isAlwaysOnChannel(SportEvent event) {
    final haystack = '${event.title} ${event.sport} ${event.league ?? ''}'
        .toLowerCase();
    return haystack.contains('24/7') ||
        haystack.contains('24 h') ||
        haystack.contains('live channel');
  }

  static const Map<String, String> _teamAliases = <String, String>{
    'uae': 'uae',
    'unitedarabemirates': 'uae',
    'usa': 'usa',
    'unitedstates': 'usa',
  };

  static String _canonTeam(String value) {
    final key = StringUtils.normalize(value).replaceAll(' ', '');
    return _teamAliases[key] ?? key;
  }

  static String _key(SportEvent event) {
    // Team identity is stronger than the kickoff hour: providers regularly
    // disagree by hours (or omit dates entirely). Group by teams first so all
    // of a match's servers land on one card.
    if (event.homeTeam != null && event.awayTeam != null) {
      final teams = <String>[
        _canonTeam(event.homeTeam!),
        _canonTeam(event.awayTeam!),
      ]..sort();
      return teams.join('|');
    }
    return StringUtils.normalize(event.title);
  }

  /// Live only between kickoff and a sane maximum match duration.
  static EventStatus _effectiveStatus(SportEvent event, DateTime now) {
    // A provider-reported FT/FINAL is terminal — trust it even inside the
    // live window below (feeds without endTime otherwise linger as "live").
    // But a future endTime (e.g. from a merged sibling event that knows the
    // schedule) overrides it, so early placeholders can't poison a merge.
    if (event.status == EventStatus.finished &&
        !(event.endTime != null && event.endTime!.isAfter(now))) {
      return EventStatus.finished;
    }
    final end = event.endTime;
    if (end != null && now.isAfter(end)) return EventStatus.finished;

    final start = event.startTime;
    if (start.difference(now) > const Duration(minutes: 5)) {
      return EventStatus.upcoming;
    }
    final maxDuration = switch (event.sportType) {
      SportType.football => const Duration(hours: 4),
      SportType.americanFootball => const Duration(hours: 4),
      SportType.basketball => const Duration(hours: 4),
      SportType.cricket => const Duration(hours: 6),
      _ => const Duration(hours: 3),
    };
    if (now.difference(start) > maxDuration) {
      return EventStatus.finished;
    }
    return EventStatus.live;
  }

  static SportEvent _merge(SportEvent a, SportEvent b, {DateTime? now}) {
    // Prefer the provider that actually knows the schedule (it publishes an
    // endTime). Failing that, prefer the latest plausible kickoff: bogus
    // placeholders are usually hours too early, and an early timestamp would
    // wrongly mark a live match as FINAL.
    final diff = a.startTime.difference(b.startTime).inMinutes.abs();
    DateTime startTime;
    if (a.endTime != null && b.endTime == null) {
      startTime = a.startTime;
    } else if (b.endTime != null && a.endTime == null) {
      startTime = b.startTime;
    } else if (diff <= 360 && b.startTime.isAfter(a.startTime)) {
      startTime = b.startTime;
    } else {
      startTime = a.startTime;
    }
    final endTime = a.endTime ?? b.endTime;
    // An undated copy's placeholder kickoff (fetch time + 30m) can sit
    // implausibly close to the shared end time; if the chosen start leaves
    // under 45 minutes of play, prefer the other copy's start.
    if (endTime != null &&
        endTime.difference(startTime) < const Duration(minutes: 45)) {
      final other = startTime == a.startTime ? b.startTime : a.startTime;
      if (endTime.difference(other) >= const Duration(minutes: 45)) {
        startTime = other;
      }
    }
    // Derive the merged status from the merged times (not just copy a's),
    // so a placeholder copy can't drag a live fixture back to upcoming.
    final status = _effectiveStatus(
      a.copyWith(startTime: startTime, endTime: endTime),
      now ?? DateTime.now(),
    );
    return a.copyWith(
      startTime: startTime,
      endTime: endTime,
      status: status,
      streams: rankStreams([...a.streams, ...b.streams]),
      sourceIds: <String>{...a.sourceIds, ...b.sourceIds}.toList(),
      leagueLogo: a.leagueLogo ?? b.leagueLogo,
      homeLogo: a.homeLogo ?? b.homeLogo,
      awayLogo: a.awayLogo ?? b.awayLogo,
      thumbnail: a.thumbnail ?? b.thumbnail,
      homeScore: a.homeScore ?? b.homeScore,
      awayScore: a.awayScore ?? b.awayScore,
      venue: a.venue ?? b.venue,
      sourceEventId: a.sourceEventId ?? b.sourceEventId,
    );
  }
}
