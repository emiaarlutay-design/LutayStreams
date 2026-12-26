import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/constants/source_endpoints.dart';
import '../../core/crypto/sportzx_crypto.dart';
import '../../core/network/api_client.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../core/utils/string_utils.dart';
import '../models/sport_event.dart';
import '../models/stream_source.dart';
import 'event_source.dart';

/// SportzX's gateway-fed catalogue. Payloads are SXR/AES encrypted; per-event
/// channel files are resolved lazily by `SportzXResolver`.
class SportzXEventSource extends EventSource {
  const SportzXEventSource(this._api);

  final ApiClient _api;

  static List<dynamic>? _seedCache;
  static DateTime? _seedAt;
  static const Duration _seedTtl = Duration(minutes: 10);

  @override
  String get id => 'sportzx';

  @override
  String get displayName => 'SportzX';

  @override
  String get description => 'Encrypted public gateway feed with many sources.';

  @override
  SourceRole get role => SourceRole.streams;

  @override
  Future<List<SportEvent>> fetchEvents() async {
    final raw = await _fetchEventsJson();
    if (raw is! List) return const <SportEvent>[];

    final events = <SportEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final info = map['eventInfo'] is Map
          ? Map<String, dynamic>.from(map['eventInfo'] as Map)
          : const <String, dynamic>{};

      final title = _firstText(<Object?>[
        info['eventName'],
        map['eventName'],
        map['title'],
      ]);
      if (title == null) continue;

      final home = _text(info['teamA']) ?? _text(map['teamA']);
      final away = _text(info['teamB']) ?? _text(map['teamB']);
      final streams = _streams(map, home, away);
      if (streams.isEmpty) continue;

      final start = _parseStart(info['startTime'] ?? map['startTime']);
      final endRaw = _text(info['endTime'] ?? map['endTime']);
      final end = endRaw == null ? null : _parseStart(endRaw);
      final status = end != null && DateTime.now().isAfter(end)
          ? EventStatus.finished
          : _status(map['status']?.toString(), start);
      events.add(
        SportEvent(
          id: 'sportzx:${map['id'] ?? title}',
          title: StringUtils.cleanFeedText(title),
          sport: StringUtils.cleanFeedText(_text(map['cat'])).isEmpty
              ? 'Sport'
              : StringUtils.cleanFeedText(_text(map['cat'])),
          league: StringUtils.cleanFeedText(_text(map['cat'])),
          homeTeam: StringUtils.isPlausibleTeam(home) ? home : null,
          awayTeam: StringUtils.isPlausibleTeam(away) ? away : null,
          homeLogo: _image(info['teamAFlag']),
          awayLogo: _image(info['teamBFlag']),
          thumbnail: _image(info['eventBanner']),
          startTime: start,
          endTime: end,
          status: status,
          streams: streams,
          sourceIds: const ['sportzx'],
          sourceEventId: map['id']?.toString(),
        ),
      );
    }
    return events;
  }

  List<StreamSource> _streams(
    Map<String, dynamic> map,
    String? home,
    String? away,
  ) {
    final streams = <StreamSource>[];
    final eventId = map['id']?.toString() ?? '';

    if (map['channels'] is List) {
      for (final item in map['channels'] as List) {
        if (item is! Map) continue;
        final channel = Map<String, dynamic>.from(item);
        final parsed = _parseLink(channel['link']?.toString() ?? '');
        if (parsed.$1.isEmpty) continue;
        // Embedded entries can be ClearKey DASH (type 1 + api kid:key) —
        // carry the key so the player can open a ClearKey session instead
        // of mislabelling the .mpd as HLS.
        final isDash = parsed.$1.toLowerCase().contains('.mpd');
        final type = channel['type']?.toString() ?? '';
        final api = channel['api']?.toString() ?? '';
        final isDrmType = StreamHeaderParser.isDrmType(type);
        streams.add(
          StreamSource(
            id: 'sportzx:$eventId:${channel['title'] ?? streams.length}',
            name: channel['title']?.toString() ?? 'Stream',
            url: parsed.$1,
            kind: isDash ? StreamKind.dash : StreamKind.hls,
            quality: StreamQualityX.parse(channel['title']?.toString() ?? ''),
            providerId: 'sportzx',
            providerPriority: 72,
            requiresDrm: isDash && isDrmType,
            drmLicense: isDash && isDrmType && api.isNotEmpty ? api : null,
            headers: parsed.$2,
          ),
        );
      }
    }

    if (streams.isEmpty && map['formatsNew'] is List) {
      for (final item in map['formatsNew'] as List) {
        if (item is! Map) continue;
        final format = Map<String, dynamic>.from(item);
        final name = format['title']?.toString() ?? 'Stream';
        final direct = _firstText(<Object?>[
          format['streamUrl'],
          format['url'],
          format['link'],
        ]);
        streams.add(
          StreamSource(
            id: 'sportzx:$eventId:$name',
            name: name,
            url: direct ?? '',
            kind: StreamKind.hls,
            quality: StreamQualityX.parse(name),
            logo: _image(format['logo']),
            providerId: 'sportzx',
            providerPriority: 72,
            channelName: name,
          ),
        );
      }
    }
    return streams;
  }

  static (String, Map<String, String>) _parseLink(String link) {
    final parts = link.split('|');
    final headers = <String, String>{};
    if (parts.length > 1) {
      for (final pair in parts.sublist(1).join('|').split('&')) {
        final index = pair.indexOf('=');
        if (index < 0) continue;
        headers[pair.substring(0, index).trim()] = pair
            .substring(index + 1)
            .trim();
      }
    }
    return (parts.first.trim(), headers);
  }

  Future<dynamic> _fetchEventsJson() async {
    Object? lastError;
    for (final gateway in SourceEndpoints.sportzXGateways) {
      try {
        final response = await _api.getJson(
          '${gateway}events.json',
          headers: const <String, String>{
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/114.0.0.0 Mobile Safari/537.36',
            'Accept': 'application/json, text/plain, */*',
          },
        );
        final data = response is Map ? response['data']?.toString() : null;
        if (data == null || data.isEmpty) continue;
        final decoded = SportzXCrypto.decode(data);
        if (decoded is List && decoded.isNotEmpty) return decoded;
        lastError = StateError('gateway returned no fixtures');
      } catch (error) {
        lastError = error;
      }
    }
    // Upstream rotated the payload cipher (v4 key is not published). Their
    // own provider falls back to a refreshed plaintext catalogue, so do the
    // same: live copy from GitHub first, bundled snapshot as the last resort.
    final seed = await _loadSeed();
    if (seed != null && seed.isNotEmpty) return seed;
    throw lastError ?? StateError('No SportzX gateway responded');
  }

  Future<List<dynamic>?> _loadSeed() async {
    final cached = _seedCache;
    if (cached != null &&
        _seedAt != null &&
        DateTime.now().difference(_seedAt!) < _seedTtl) {
      return cached;
    }
    try {
      final remote = await _api.getJson(SourceEndpoints.sportzXSeed);
      if (remote is List && remote.isNotEmpty) {
        _seedCache = remote;
        _seedAt = DateTime.now();
        return remote;
      }
    } catch (_) {}
    try {
      final text = await rootBundle.loadString(
        SourceEndpoints.sportzXSeedAsset,
      );
      final local = jsonDecode(text);
      if (local is List && local.isNotEmpty) {
        _seedCache = local;
        _seedAt = DateTime.now();
        return local;
      }
    } catch (_) {}
    return null;
  }

  static String? _firstText(List<Object?> values) {
    for (final value in values) {
      final text = _text(value);
      if (text != null) return text;
    }
    return null;
  }

  static String? _text(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty || text.toLowerCase() == 'null' ? null : text;
  }

  static String? _image(Object? value) {
    final text = _text(value);
    return (text == null || !text.startsWith('http')) ? null : text;
  }

  static DateTime _parseStart(Object? raw) {
    final text = _text(raw);
    if (text == null) return DateTime.now();
    try {
      return DateFormat('yyyy/MM/dd HH:mm:ss Z').parseUTC(text).toLocal();
    } catch (_) {
      return DateTime.now();
    }
  }

  static EventStatus _status(String? raw, DateTime start) {
    final text = (raw ?? '').toUpperCase();
    if (text.contains('LIVE')) return EventStatus.live;
    if (text.contains('FT') || text.contains('END')) {
      return EventStatus.finished;
    }
    return DateTime.now().isBefore(start)
        ? EventStatus.upcoming
        : EventStatus.live;
  }
}
