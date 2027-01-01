import 'dart:convert';

import '../../core/network/api_client.dart';
import '../../core/utils/string_utils.dart';
import '../models/sport_event.dart';
import '../models/stream_source.dart';
import 'event_source.dart';
import 'm3u_playlist_source.dart';

typedef SportifyDecrypt = String Function(String raw);
typedef SportifyPathResolver = String? Function(String id);

/// One provider ported from `harsh-found/sportify-api`.
class SportifySpec {
  SportifySpec({
    required this.id,
    required this.displayName,
    required this.description,
    required this.docsUrl,
    required this.defaultBase,
    required this.userAgent,
    required this.eventPath,
    required this.scheme,
    required this.decrypt,
    required this.pathResolver,
    this.fallbackBases = const <String>[],
    this.firebaseUrl,
    this.appId,
    this.instanceId,
    this.configKeys = const <String>[],
    this.mirrorConfigKeys = const <String>[],
    this.baseResolverUrl,
    this.envelopeKey,
    this.wrapperKey,
    this.fallbackPlaylists = const <String>[],
  });

  final String id;
  final String displayName;
  final String description;
  final String docsUrl;
  final String defaultBase;
  final List<String> fallbackBases;
  final String userAgent;
  final String eventPath;
  final String scheme;
  final String? firebaseUrl;
  final String? appId;
  final String? instanceId;
  final List<String> configKeys;
  final List<String> mirrorConfigKeys;
  final String? baseResolverUrl;
  final String? envelopeKey;
  final String? wrapperKey;
  final List<String> fallbackPlaylists;
  final SportifyDecrypt decrypt;
  final SportifyPathResolver pathResolver;
}

/// Caches Firebase-derived endpoints so catalogue and stream resolution agree.
final class SportifyEndpoints {
  SportifyEndpoints(this._api);

  final ApiClient _api;
  final Map<String, Future<List<String>>> _cache = {};
  final Map<String, DateTime> _cachedAt = {};

  static const Duration _ttl = Duration(minutes: 15);

  Future<List<String>> bases(SportifySpec spec) {
    final cached = _cache[spec.id];
    final cachedAt = _cachedAt[spec.id];
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _ttl) {
      return cached;
    }
    final future = _resolve(spec);
    _cache[spec.id] = future;
    _cachedAt[spec.id] = DateTime.now();
    return future;
  }

  void invalidate() {
    _cache.clear();
    _cachedAt.clear();
  }

  Future<List<String>> _resolve(SportifySpec spec) async {
    final bases = <String>[spec.defaultBase, ...spec.fallbackBases];
    if (spec.firebaseUrl != null && spec.appId != null) {
      try {
        final response = await _api.postJson(
          spec.firebaseUrl!,
          body: <String, String>{
            'appId': spec.appId!,
            'appInstanceId': spec.instanceId ?? '${spec.id}_node',
          },
          headers: const <String, String>{'Content-Type': 'application/json'},
        );
        final entries = response is Map ? response['entries'] : null;
        if (entries is Map) {
          for (final key in spec.configKeys) {
            final value = entries[key]?.toString();
            if (value != null && value.isNotEmpty) {
              final cleaned = value.replaceFirst(RegExp(r'/+$'), '');
              if (cleaned.startsWith('http')) {
                bases.insert(0, cleaned);
              }
            }
          }
          for (final key in spec.mirrorConfigKeys) {
            final value = entries[key]?.toString();
            if (value != null && value.isNotEmpty) {
              final cleaned = value.replaceFirst(RegExp(r'/+$'), '');
              if (cleaned.startsWith('http') && !bases.contains(cleaned)) {
                bases.add(cleaned);
              }
            }
          }
        }
      } catch (_) {}
    }
    if (spec.baseResolverUrl != null) {
      try {
        final text = (await _api.getText(spec.baseResolverUrl!)).trim();
        if (text.startsWith('http')) {
          final cleaned = text.replaceFirst(RegExp(r'/+$'), '');
          bases.insert(0, cleaned);
        }
      } catch (_) {}
    }
    return bases.toSet().toList();
  }
}

/// Generic catalogue source for all six sportify-api providers.
class SportifySource extends EventSource {
  SportifySource(this._api, this._endpoints, this.spec);

  final ApiClient _api;
  final SportifyEndpoints _endpoints;
  final SportifySpec spec;

  @override
  String get id => spec.id;

  @override
  String get displayName => spec.displayName;

  @override
  String get description => spec.description;

  @override
  SourceRole get role => SourceRole.streams;

  /// Reason the last attempt failed, surfaced in Settings → Sources instead
  /// of silently reporting "upstream has no live events".
  String? lastError;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    final bases = await _endpoints.bases(spec);
    lastError = null;
    final errors = <String>[];
    for (final base in bases) {
      List<SportEvent>? events;
      try {
        final text = await _api.getText(
          '$base/${spec.eventPath}',
          headers: <String, String>{'User-Agent': spec.userAgent},
        );
        if (text.trim().isEmpty) {
          errors.add('$base: empty response');
          continue;
        }
        Object decoded;
        if (spec.envelopeKey != null) {
          final envelope = jsonDecode(text);
          final encrypted = envelope is Map
              ? envelope[spec.envelopeKey]?.toString()
              : null;
          if (encrypted == null || encrypted.isEmpty) {
            errors.add('$base: missing envelope');
            continue;
          }
          decoded = jsonDecode(spec.decrypt(encrypted));
        } else {
          decoded = jsonDecode(spec.decrypt(text));
        }
        final raw = decoded is List
            ? decoded
            : decoded is Map
            ? (decoded['events'] ?? decoded['channels'] ?? const <dynamic>[])
            : const <dynamic>[];
        if (raw is! List) {
          errors.add('$base: unexpected payload');
          continue;
        }
        events = <SportEvent>[];
        for (final item in raw) {
          final event = _event(item);
          if (event != null) events.add(event);
        }
      } catch (error) {
        errors.add('$base: ${error.toString().split('\n').first}');
        continue;
      }
      // Only accept a base whose payload actually decoded. A 200 HTML warning
      // page or stale mirror must not stop us from trying the remaining hosts.
      if (events.isNotEmpty) {
        lastError = null;
        if (spec.id == 'playfy') events.addAll(await _fetchHighlights());
        return events;
      }
      errors.add('$base: no usable fixtures');
    }
    if (spec.fallbackPlaylists.isNotEmpty) {
      final fallback = <SportEvent>[];
      for (final url in spec.fallbackPlaylists) {
        fallback.addAll(await _fetchFallbackPlaylist(url));
      }
      if (fallback.isNotEmpty) {
        lastError = null;
        return fallback;
      }
    }
    lastError = errors.isEmpty ? 'no endpoints' : errors.join(' | ');
    return const <SportEvent>[];
  }

  Future<List<SportEvent>> _fetchHighlights() async {
    final bases = await _endpoints.bases(spec);
    for (final base in bases) {
      try {
        final text = await _api.getText('$base/cats/highlights.json');
        String encrypted = text;
        if (spec.envelopeKey != null) {
          final envelope = jsonDecode(text);
          if (envelope is Map) {
            encrypted = envelope[spec.envelopeKey]!.toString();
          }
        }
        final decoded = jsonDecode(spec.decrypt(encrypted));
        final raw = decoded is Map
            ? (decoded['channels'] ?? const <dynamic>[])
            : decoded;
        if (raw is! List) continue;
        final events = <SportEvent>[];
        for (final item in raw) {
          if (item is! Map || item['id'] == null) continue;
          final title = StringUtils.cleanFeedText(item['title']?.toString());
          events.add(
            SportEvent(
              id: 'playfy:${item['id']}',
              title: title.isEmpty ? 'PlayFy Highlight' : title,
              sport: 'Sports Highlights',
              startTime: DateTime.now().subtract(const Duration(days: 1)),
              status: EventStatus.finished,
              thumbnail: item['image']?.toString(),
              streams: <StreamSource>[
                StreamSource(
                  id: 'playfy:${item['id']}',
                  name: title.isEmpty ? 'PlayFy Highlight' : title,
                  url: 'playfy://${item['id']}',
                  kind: StreamKind.embed,
                  providerId: 'playfy',
                  providerPriority: 55,
                  isEmbed: true,
                ),
              ],
              sourceIds: const <String>['playfy'],
            ),
          );
        }
        return events;
      } catch (_) {}
    }
    return const <SportEvent>[];
  }

  Future<List<SportEvent>> _fetchFallbackPlaylist(String url) async {
    try {
      final channels = await M3uPlaylistSource(
        _api,
        id: spec.id,
        name: spec.displayName,
        url: url,
        sportsOnly: false,
        dropDrm: true,
        defaultHeaders: const <String, String>{'User-Agent': 'okhttp/4.9.2'},
      ).fetch();
      final events = <SportEvent>[];
      for (final channel in channels) {
        if (!channel.isSports) continue;
        final teams = StringUtils.teamsFromTitle(channel.name);
        events.add(
          SportEvent(
            id: '${spec.id}:pl:${channel.id}',
            title: StringUtils.cleanFeedText(channel.name),
            sport: channel.group,
            league: channel.group,
            homeTeam: teams.$1,
            awayTeam: teams.$2,
            homeLogo: channel.logo,
            startTime: DateTime.now().subtract(const Duration(hours: 1)),
            status: EventStatus.live,
            streams: <StreamSource>[
              StreamSource(
                id: '${spec.id}:pl:${channel.id}',
                name: channel.name,
                url: channel.url,
                kind: StreamKind.hls,
                quality: StreamQualityX.parse(channel.name),
                logo: channel.logo,
                providerId: spec.id,
                providerPriority: 55,
                headers: channel.headers,
              ),
            ],
            sourceIds: <String>[spec.id],
          ),
        );
      }
      return events;
    } catch (_) {
      return const <SportEvent>[];
    }
  }

  SportEvent? _event(Object? item) {
    if (item is! Map) return null;
    var map = Map<String, dynamic>.from(item);
    if (spec.wrapperKey != null) {
      final wrapped = map[spec.wrapperKey];
      if (wrapped is String) {
        try {
          map = Map<String, dynamic>.from(jsonDecode(wrapped) as Map);
        } catch (_) {
          return null;
        }
      } else if (wrapped is Map) {
        map = Map<String, dynamic>.from(wrapped);
      } else {
        return null;
      }
    }
    if (map['visible'] == false) return null;

    final home = _first(map, const <String>['teamAName', 'teamA', 'homeTeam']);
    final away = _first(map, const <String>['teamBName', 'teamB', 'awayTeam']);
    final info = map['eventInfo'];
    final infoMap = info is Map ? Map<String, dynamic>.from(info) : null;

    String title;
    if (spec.id == 'cricify' || spec.id == 'sportzx2') {
      title =
          _first(map, const <String>['eventName', 'title', 'name']) ??
          'Live Event';
      if (infoMap != null) {
        final a = _first(infoMap, const <String>['teamA', 'homeTeam']);
        final b = _first(infoMap, const <String>['teamB', 'awayTeam']);
        if (a != null && b != null) {
          title = a == b ? a : '$a vs $b';
        }
      }
    } else {
      final base = _first(map, const <String>['eventName', 'title', 'name']);
      title = home != null && away != null
          ? '$base ($home vs $away)'
          : base ?? 'Live Match';
    }
    title = _clean(title);

    var links =
        _first(map, const <String>['links', 'slug', 'id', 'link']) ?? '';
    final lowerLinks = links.toLowerCase();
    if (lowerLinks.contains('no_link') ||
        const <String>{'ok', 'null', 'none', 'n/a'}.contains(lowerLinks)) {
      links = '';
    }
    final direct = _directStream(map);
    final placeholder = links.isEmpty
        ? '${spec.defaultBase}/live'
        : '${spec.scheme}${Uri.encodeComponent(links)}';
    final streamId = '${spec.id}:${links.isNotEmpty ? links : title}';

    final date = _first(map, const <String>['date', 'startTime']);
    final time = _first(map, const <String>['time']);
    var parsed = _parseDate(date, time);
    // DudeTV-shaped entries (Cricify/SportzX-API) carry the kickoff only
    // inside eventInfo. Without this fallback they got a now+30m placeholder
    // start that outranked the real kickoff during aggregation merging and
    // kept already-started matches "upcoming" instead of live.
    if (parsed == null && infoMap != null) {
      parsed = _parseDate(
        _first(infoMap, const <String>['startTime', 'start_time', 'startsAt']),
        _first(infoMap, const <String>['time']),
      );
    }
    // Template feeds publish end_date/end_time (and DudeTV-shaped entries
    // carry eventInfo.endTime). Without them, aggregation can only guess
    // the finish from a multi-hour window and finished matches linger as
    // "live" (e.g. in the Multiview picker).
    var end =
        _parseDate(
          _first(map, const <String>['end_date', 'endDate', 'dateEnd']),
          _first(map, const <String>['end_time', 'endTime', 'timeEnd']),
        ) ??
        (infoMap == null
            ? null
            : _parseDate(_first(infoMap, const <String>['endTime']), null));
    if (end != null && parsed != null && end.isBefore(parsed)) end = null;
    // Explicitly old fixtures are dropped. Undated rows are kept as *upcoming*
    // with a neutral placeholder instead of pretending they just kicked off.
    if (parsed != null &&
        parsed.isBefore(DateTime.now().subtract(const Duration(hours: 6)))) {
      return null;
    }
    final start = parsed ?? DateTime.now().add(const Duration(minutes: 30));
    final status = parsed == null ? EventStatus.upcoming : _status(start);

    return SportEvent(
      // Event ids are used as a single GoRouter path segment — never emit '/'.
      id: '${spec.id}_${_safeId(links.isNotEmpty ? links : title)}',
      title: title,
      sport:
          _first(map, const <String>['category', 'eventCat', 'sport']) ??
          (spec.id == 'cricify' ? 'Cricket' : 'Sport'),
      league: infoMap != null
          ? _first(infoMap, const <String>['eventCat', 'league'])
          : null,
      homeTeam: home,
      awayTeam: away,
      startTime: start,
      endTime: end,
      status: status,
      thumbnail:
          _first(map, const <String>[
            'eventLogo',
            'eventBanner',
            'image',
            'logo',
          ]) ??
          (infoMap != null
              ? _first(infoMap, const <String>['eventBanner', 'eventLogo'])
              : null) ??
          (spec.id == 'livxow'
              ? _first(map, const <String>['teamAFlag'])
              : null),
      streams: <StreamSource>[
        StreamSource(
          id: streamId,
          name: spec.displayName,
          url: direct ?? placeholder,
          kind: direct == null ? StreamKind.embed : StreamKind.hls,
          isEmbed: direct == null,
          providerId: spec.id,
          providerPriority: 60,
          headers: <String, String>{'User-Agent': spec.userAgent},
          embedUrl: direct == null ? placeholder : null,
          embedHeaders: direct == null
              ? <String, String>{'User-Agent': spec.userAgent}
              : null,
        ),
      ],
      sourceIds: <String>[spec.id],
    );
  }

  String? _directStream(Map<String, dynamic> map) {
    if (spec.id != 'cricify') return null;
    final formats = map['formats'];
    if (formats is! List) return null;
    for (final format in formats) {
      if (format is! Map) continue;
      final link = format['webLink']?.toString() ?? '';
      if (link.startsWith('http') && !link.contains('.mpd')) return link;
    }
    return null;
  }

  static String _safeId(String value) => base64Url.encode(utf8.encode(value));

  static String _clean(String value) => value
      .replaceAll(
        RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]', unicode: true),
        '',
      )
      .trim();

  static String? _first(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key]?.toString().trim();
      if (value != null && value.isNotEmpty && value != 'null') return value;
    }
    return null;
  }

  static DateTime? _parseDate(String? date, String? time) {
    if (date == null || date.isEmpty) return null;
    final text = time == null || time.isEmpty ? date : '$date $time';
    final iso = DateTime.tryParse(text) ?? DateTime.tryParse(date);
    if (iso != null) return iso;
    // Recovered template apps use dd/MM/yyyy + HH:mm:ss, in UTC (verified
    // against DudeTV's +0000 times for the same fixtures). Parsing them as
    // device-local shifted kickoffs/ends by the UTC offset — with end
    // times now honored, that wrongly finished live matches hours early
    // on devices ahead of UTC.
    final match = RegExp(
      r'^(\d{1,2})/(\d{1,2})/(\d{4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?',
    ).firstMatch(text.trim());
    if (match != null) {
      return DateTime.utc(
        int.parse(match.group(3)!),
        int.parse(match.group(2)!),
        int.parse(match.group(1)!),
        int.parse(match.group(4) ?? '0'),
        int.parse(match.group(5) ?? '0'),
        int.parse(match.group(6) ?? '0'),
      ).toLocal();
    }
    // DudeTV-shaped feeds use yyyy/MM/dd HH:mm:ss ±zzzz (also UTC-based).
    final ymd = RegExp(
      r'^(\d{4})/(\d{1,2})/(\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?',
    ).firstMatch(text.trim());
    if (ymd == null) return null;
    return DateTime.utc(
      int.parse(ymd.group(1)!),
      int.parse(ymd.group(2)!),
      int.parse(ymd.group(3)!),
      int.parse(ymd.group(4) ?? '0'),
      int.parse(ymd.group(5) ?? '0'),
      int.parse(ymd.group(6) ?? '0'),
    ).toLocal();
  }

  static EventStatus _status(DateTime start) {
    final now = DateTime.now();
    if (start.isAfter(now.add(const Duration(hours: 2)))) {
      return EventStatus.upcoming;
    }
    if (start.isBefore(now.subtract(const Duration(hours: 36)))) {
      return EventStatus.finished;
    }
    return EventStatus.live;
  }
}
