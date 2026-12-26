import '../../core/network/api_client.dart';
import '../models/iptv_channel.dart';
import '../sources/m3u_playlist_source.dart';

class PlaylistConfig {
  const PlaylistConfig({
    required this.id,
    required this.name,
    required this.url,
    this.sportsOnly = true,
  });

  final String id;
  final String name;
  final String url;
  final bool sportsOnly;
}

class IptvRepository {
  IptvRepository(this._api);

  final ApiClient _api;

  List<IptvChannel>? _cache;
  DateTime? _cacheAt;
  static const Duration _cacheTtl = Duration(minutes: 30);

  /// Custom M3U playlists are no longer supported, and no playlists are
  /// bundled — channel matching therefore has no feeds to load.
  List<PlaylistConfig> get activePlaylists => const <PlaylistConfig>[];

  Future<List<IptvChannel>> fetchAll({bool force = false}) async {
    if (!force &&
        _cache != null &&
        _cacheAt != null &&
        DateTime.now().difference(_cacheAt!) < _cacheTtl) {
      return _cache!;
    }
    final futures = activePlaylists.map(_safeFetch).toList();
    final results = await Future.wait(futures, eagerError: false);
    final seen = <String>{};
    final channels = <IptvChannel>[];
    for (final batch in results) {
      for (final channel in batch) {
        final key = '${channel.name.toLowerCase()}|${channel.url}';
        if (seen.add(key)) channels.add(channel);
      }
    }
    channels.retainWhere((channel) => channel.isSports);
    if (channels.isNotEmpty) {
      _cache = channels;
      _cacheAt = DateTime.now();
    }
    return channels;
  }

  Future<List<IptvChannel>> _safeFetch(PlaylistConfig config) async {
    try {
      final source = M3uPlaylistSource(
        _api,
        id: config.id,
        name: config.name,
        url: config.url,
        sportsOnly: true,
      );
      return await source.fetch();
    } catch (_) {
      return const <IptvChannel>[];
    }
  }
}
