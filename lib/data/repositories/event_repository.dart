import '../../core/network/api_client.dart';
import '../models/app_settings.dart';
import '../models/sport_event.dart';
import '../sources/dude_tv_source.dart';
import '../sources/event_source.dart';
import '../sources/sportify_source.dart';
import '../sources/sportify_specs.dart';
import '../sources/sportzx_source.dart';
import '../sources/the_sports_db_source.dart';
import 'event_cache.dart';

class SourceStatus {
  const SourceStatus(this.id, this.name, this.count, this.error);

  final String id;
  final String name;
  final int count;
  final String? error;

  bool get failed => error != null;
}

/// Fetches from every enabled provider and returns raw events.
/// Merging / ranking happens in the domain layer.
class EventRepository {
  EventRepository(
    this._api,
    this._settings,
    this._cache, [
    SportifyEndpoints? sportifyEndpoints,
  ]) : _sportify = sportifyEndpoints ?? SportifyEndpoints(_api);

  final ApiClient _api;
  final AppSettings _settings;
  final EventCache _cache;
  final SportifyEndpoints _sportify;

  List<SportEvent>? _memory;
  String? _memoryKey;
  DateTime? _memoryAt;

  static const Duration _memoryTtl = Duration(seconds: 45);

  Future<List<SportEvent>>? _fetching;

  final Map<String, SourceStatus> _status = <String, SourceStatus>{};
  Map<String, SourceStatus> get sourceStatuses =>
      Map<String, SourceStatus>.unmodifiable(_status);

  /// Immediately available events (memory first, then the last-good disk copy).
  List<SportEvent> get cachedEvents {
    if (_memory != null && _memory!.isNotEmpty) return _memory!;
    return _cache.read();
  }

  List<EventSource> buildSources() {
    final sources = <EventSource>[
      DudeTvEventSource(_api),
      TheSportsDbEventSource(_api),
      SportzXEventSource(_api),
      for (final spec in SportifySpecs.all)
        SportifySource(_api, _sportify, spec),
    ];
    // TheSportsDB is the metadata backbone (crests, scores, fixtures) and is
    // always active — its toggle in Settings is intentionally read-only.
    return sources
        .where(
          (source) =>
              source.id == 'thesportsdb' || _settings.isEnabled(source.id),
        )
        .toList(growable: false);
  }

  Future<List<SportEvent>> fetchAll({bool force = false}) {
    // Coalesce concurrent fetches so they don't overwrite each other's memory
    // cache writes.
    if (!force && _fetching != null) return _fetching!;
    final pending = _fetchAll(force: force);
    _fetching = pending;
    // Release the in-flight slot when this fetch settles, otherwise every
    // later non-forced call keeps receiving this completed future and the
    // memory-cache TTL never gets a chance to refresh the feed.
    void clear() {
      if (identical(_fetching, pending)) _fetching = null;
    }

    pending.then<void>((_) => clear(), onError: (Object _) => clear());
    return pending;
  }

  Future<List<SportEvent>> _fetchAll({bool force = false}) async {
    final key = _settings.enabledSourceIds.toList()..sort();
    final cacheKey = key.join(',');
    final now = DateTime.now();

    if (!force &&
        _memory != null &&
        _memory!.isNotEmpty &&
        _memoryKey == cacheKey &&
        _memoryAt != null &&
        now.difference(_memoryAt!) < _memoryTtl) {
      return _memory!;
    }

    // A manual refresh must re-read Firebase RC endpoints too: providers
    // rotate hosts mid-day, and cached bases survive for the process lifetime.
    if (force) _sportify.invalidate();
    final futures = buildSources().map(_safeFetch).toList();
    final results = await Future.wait(futures, eagerError: false);
    final events = results.expand((events) => events).toList(growable: false);

    if (events.isNotEmpty) {
      _memory = events;
      _memoryKey = cacheKey;
      _memoryAt = now;
      await _cache.write(events);
    }
    return events;
  }

  Future<List<SportEvent>> _safeFetch(EventSource source) async {
    try {
      final events = await source.fetchEvents();
      final detail = source is SportifySource ? source.lastError : null;
      _status[source.id] = SourceStatus(
        source.id,
        source.displayName,
        events.length,
        events.isEmpty ? detail : null,
      );
      return events;
    } catch (error) {
      _status[source.id] = SourceStatus(
        source.id,
        source.displayName,
        0,
        error.toString(),
      );
      return const <SportEvent>[];
    }
  }

  Future<void> invalidate() async {
    _memory = null;
    _memoryKey = null;
    _memoryAt = null;
    await _cache.clear();
  }
}
