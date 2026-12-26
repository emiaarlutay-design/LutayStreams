import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/di/providers.dart';
import '../data/models/highlight.dart' show HighlightItem;
import '../data/models/iptv_channel.dart';
import '../data/models/sport_event.dart';
import '../data/repositories/event_cache.dart';
import '../data/repositories/highlights_repository.dart'
    show highlightsRepositoryProvider;
import '../data/repositories/event_repository.dart'
    show EventRepository, SourceStatus;
import '../data/repositories/iptv_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/sources/sportify_source.dart';
import 'services/channel_matcher_service.dart';
import 'services/event_aggregation_service.dart';
import 'services/resolvers/ak47_resolver.dart';
import 'services/resolvers/sportify_resolver.dart';
import 'services/resolvers/sportzx_resolver.dart';
import 'services/resolvers/stream_resolution_service.dart';
import 'services/resolvers/webview_embed_resolver.dart';
import 'services/stream_resolver_service.dart';

/// A single shared tick so every card's countdown / elapsed time updates
/// without each card owning a timer.
final clockProvider = StreamProvider<DateTime>((ref) async* {
  yield DateTime.now();
  while (true) {
    await Future<void>.delayed(const Duration(seconds: 30));
    yield DateTime.now();
  }
});

final sportifyEndpointsProvider = Provider<SportifyEndpoints>((ref) {
  return SportifyEndpoints(ref.watch(apiClientProvider));
});

final eventRepositoryProvider = Provider<EventRepository>((ref) {
  // Only the enabled-source set affects repository behaviour; watching
  // the whole settings object recreated it (cold memory cache → full
  // refetch + re-aggregation) on EVERY unrelated settings toggle.
  ref.watch(settingsProvider.select((settings) => settings.enabledSourceIds));
  return EventRepository(
    ref.watch(apiClientProvider),
    ref.read(settingsProvider),
    EventCache(ref.watch(sharedPreferencesProvider)),
    ref.watch(sportifyEndpointsProvider),
  );
});

final iptvRepositoryProvider = Provider<IptvRepository>((ref) {
  return IptvRepository(ref.watch(apiClientProvider));
});

final streamResolverProvider = Provider<StreamResolutionService>((ref) {
  final api = ref.watch(apiClientProvider);
  return StreamResolutionService(
    dudeTv: DudeTvStreamResolver(api),
    sportzX: SportzXResolver(api),
    ak47: Ak47Resolver(api),
    sportify: SportifyResolver(api, ref.watch(sportifyEndpointsProvider)),
    webViewProbe: WebViewEmbedProbe.instance,
  );
});

final iptvChannelsProvider = FutureProvider.autoDispose<List<IptvChannel>>((
  ref,
) {
  return ref.watch(iptvRepositoryProvider).fetchAll();
});

/// Per-source outcome of the last refresh, shown in Settings for diagnosis.
final sourceStatusProvider = Provider<Map<String, SourceStatus>>((ref) {
  ref.watch(eventsProvider);
  return ref.watch(eventRepositoryProvider).sourceStatuses;
});

/// Last-good events, available synchronously for instant cold-start rendering.
final cachedEventsProvider = Provider<List<SportEvent>>((ref) {
  return ref.watch(eventRepositoryProvider).cachedEvents;
});

/// The one feed every screen consumes. IPTV matching is deliberately NOT part
/// of this future — large M3U playlists are loaded lazily by the detail screen.
final eventsProvider = FutureProvider.autoDispose<List<SportEvent>>((
  ref,
) async {
  final raw = await ref.watch(eventRepositoryProvider).fetchAll();
  return EventAggregationService.aggregate(raw);
});

/// Optional broadcaster feeds for a single event, loaded on demand.
final eventChannelMatchesProvider =
    FutureProvider.family<List<ChannelMatch>, String>((ref, eventId) async {
      final events = ref.watch(eventsProvider).value ?? const <SportEvent>[];
      final event = events.firstWhere(
        (item) => item.id == eventId,
        orElse: () => throw StateError('Event not found'),
      );
      final channels = await ref.watch(iptvChannelsProvider.future);
      return ChannelMatcherService.match(event, channels);
    });

final liveEventsProvider = Provider<List<SportEvent>>((ref) {
  return (ref.watch(eventsProvider).value ?? const <SportEvent>[])
      .where((event) => event.isLive)
      .toList(growable: false);
});

/// Match highlights. Auto-disposed, so reopening the tab refetches; the
/// shell also invalidates it on every app launch/resume (see AppShell).
final highlightsProvider = FutureProvider.autoDispose<List<HighlightItem>>((
  ref,
) async {
  final settings = ref.watch(settingsProvider);
  if (!settings.highlightsEnabled) return const <HighlightItem>[];
  return ref.watch(highlightsRepositoryProvider).fetchHighlights();
});
