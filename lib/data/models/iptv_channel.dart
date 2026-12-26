import 'package:equatable/equatable.dart';

import 'stream_source.dart';

/// A channel parsed from any M3U playlist.
class IptvChannel extends Equatable {
  const IptvChannel({
    required this.id,
    required this.name,
    required this.url,
    required this.group,
    this.logo,
    this.tvgId,
    this.playlistId = 'custom',
    this.headers = const <String, String>{},
    this.keywords = const <String>[],
  });

  final String id;
  final String name;
  final String url;
  final String group;
  final String? logo;
  final String? tvgId;
  final String playlistId;
  final Map<String, String> headers;
  final List<String> keywords;

  /// YouTube / Twitch links cannot be decoded by the native player.
  bool get isWebOnly {
    final lower = url.toLowerCase();
    return lower.contains('youtube.com') ||
        lower.contains('youtu.be') ||
        lower.contains('twitch.tv');
  }

  bool get isSports {
    final haystack = '$group ${keywords.join(' ')}'.toLowerCase();
    return haystack.contains('sport') ||
        haystack.contains('football') ||
        haystack.contains('cricket') ||
        haystack.contains('f1') ||
        haystack.contains('nba') ||
        haystack.contains('nfl') ||
        haystack.contains('ufc') ||
        haystack.contains('wwe');
  }

  StreamSource toStreamSource({int priority = 0}) => StreamSource(
    id: 'iptv:$playlistId:$id',
    name: name,
    url: url,
    kind: url.toLowerCase().contains('.mpd') ? StreamKind.dash : StreamKind.hls,
    quality: StreamQualityX.parse(name),
    logo: logo,
    providerId: 'iptv:$playlistId',
    providerPriority: priority,
    headers: headers,
    isIptv: true,
    isEmbed: isWebOnly,
    channelName: name,
  );

  @override
  List<Object?> get props => [id, name, url, playlistId];
}
