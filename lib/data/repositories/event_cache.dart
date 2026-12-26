import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/sport_event.dart';

/// Last-good event list on disk. Lets the UI render instantly on a cold start
/// while the live sources are being refreshed in the background.
class EventCache {
  const EventCache(this._prefs);

  final SharedPreferences _prefs;
  static const String key = 'cache.events.v2';
  static const int maxEvents = 300;

  List<SportEvent> read() {
    try {
      final raw = _prefs.getString(key);
      if (raw == null || raw.isEmpty) return const <SportEvent>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <SportEvent>[];
      return decoded
          .whereType<Map>()
          .map((item) => SportEvent.fromJson(Map<String, dynamic>.from(item)))
          .where(_isRetained)
          .toList(growable: false);
    } catch (_) {
      return const <SportEvent>[];
    }
  }

  /// Retired providers must not reappear from a last-good disk cache written
  /// before they were removed.
  static const Set<String> _retiredProviderIds = <String>{
    'timstreams',
    'ppvst',
    'scorezone',
    'streamfree',
  };

  static bool _isRetained(SportEvent event) {
    for (final providerId in _retiredProviderIds) {
      if (event.id.startsWith('$providerId:') ||
          event.sourceIds.contains(providerId) ||
          event.streams.any((stream) => stream.providerId == providerId)) {
        return false;
      }
    }
    return true;
  }

  Future<void> write(List<SportEvent> events) async {
    if (events.isEmpty) return;
    try {
      final trimmed = events.take(maxEvents).toList();
      await _prefs.setString(
        key,
        jsonEncode(trimmed.map((event) => event.toJson()).toList()),
      );
    } catch (_) {
      // A full/oversized preferences store must never break the feed.
    }
  }

  Future<void> clear() => _prefs.remove(key);
}
