import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

enum StreamKind { hls, dash, mp4, flv, embed, iptv }

extension StreamKindX on StreamKind {
  String get label => switch (this) {
    StreamKind.hls => 'HLS',
    StreamKind.dash => 'DASH',
    StreamKind.mp4 => 'MP4',
    StreamKind.flv => 'FLV',
    StreamKind.embed => 'Embed',
    StreamKind.iptv => 'IPTV',
  };
}

enum StreamQuality { uhd4k, fullHd, hd, sd, low, unknown }

extension StreamQualityX on StreamQuality {
  String get label => switch (this) {
    StreamQuality.uhd4k => '4K',
    StreamQuality.fullHd => 'FHD',
    StreamQuality.hd => 'HD',
    StreamQuality.sd => 'SD',
    StreamQuality.low => 'LOW',
    StreamQuality.unknown => '—',
  };

  int get rank => switch (this) {
    StreamQuality.uhd4k => 500,
    StreamQuality.fullHd => 400,
    StreamQuality.hd => 300,
    StreamQuality.sd => 200,
    StreamQuality.low => 100,
    StreamQuality.unknown => 0,
  };

  static StreamQuality parse(String value) {
    final text = value.toUpperCase();
    if (text.contains('4K') || text.contains('UHD')) return StreamQuality.uhd4k;
    if (text.contains('FHD') || text.contains('1080')) {
      return StreamQuality.fullHd;
    }
    if (text.contains('HD') || text.contains('720')) return StreamQuality.hd;
    if (text.contains('SD') || text.contains('480')) return StreamQuality.sd;
    if (text.contains('LOW')) return StreamQuality.low;
    return StreamQuality.unknown;
  }
}

/// A single playable choice for an event, or a matched IPTV channel feed.
class StreamSource extends Equatable {
  const StreamSource({
    required this.id,
    required this.name,
    required this.url,
    this.kind = StreamKind.hls,
    this.quality = StreamQuality.unknown,
    this.logo,
    this.language,
    this.providerId = 'unknown',
    this.providerPriority = 0,
    this.headers = const <String, String>{},
    this.requiresDrm = false,
    this.drmLicense,
    this.isEmbed = false,
    this.isIptv = false,
    this.channelName,
    this.embedUrl,
    this.embedHeaders,
  });

  final String id;
  final String name;
  final String url;
  final StreamKind kind;
  final StreamQuality quality;
  final String? logo;
  final String? language;
  final String providerId;
  final int providerPriority;
  final Map<String, String> headers;
  final bool requiresDrm;
  final String? drmLicense;
  final bool isEmbed;
  final bool isIptv;
  final String? channelName;

  /// The provider page/URL this source was minted from. Kept so short-lived
  /// tokens can be re-minted when the user opens the stream instead of
  /// replaying a URL that expired while browsing.
  final String? embedUrl;
  final Map<String, String>? embedHeaders;

  bool get hasUrl => url.trim().isNotEmpty;

  /// ClearKey DASH sources (Willow/Fancode in SportzX/DudeTV feeds) carry
  /// their `kid:key` pair (hex) in [drmLicense]. The Better Player backend
  /// configures an ExoPlayer ClearKey session from it, so they are playable
  /// exactly like HLS. Unkeyed DRM (Widevine-only) stays unplayable.
  bool get hasClearKey {
    final license = drmLicense;
    if (!requiresDrm || license == null) return false;
    final parts = license.split(':');
    if (parts.length != 2) return false;
    bool isHex(String value) {
      final clean = value.replaceAll('-', '').trim();
      return clean.length >= 32 &&
          clean.length.isEven &&
          RegExp(r'^[0-9a-fA-F]+$').hasMatch(clean);
    }

    return isHex(parts[0]) && isHex(parts[1]);
  }

  // Embeds are listed and resolved when opened; only blank URLs are useless.
  bool get isPlayable => hasUrl;

  bool get isDash => kind == StreamKind.dash;

  /// DASH (including ClearKey) is only supported by Android's Media3 backend;
  /// iOS's AVPlayer path cannot play it, so DASH is excluded there while all
  /// HLS streams remain available.
  bool get isSupportedOnDevice =>
      hasUrl && (!isDash || defaultTargetPlatform != TargetPlatform.iOS);

  bool canPlayOn({required bool supportsWebView}) =>
      isSupportedOnDevice &&
      (!requiresDrm || hasClearKey) &&
      (supportsWebView || !isEmbed);

  StreamSource copyWith({
    String? id,
    String? name,
    String? url,
    Map<String, String>? headers,
    int? providerPriority,
    bool? requiresDrm,
    String? drmLicense,
    bool? isEmbed,
    StreamKind? kind,
    String? channelName,
    String? embedUrl,
    Map<String, String>? embedHeaders,
  }) {
    return StreamSource(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      kind: kind ?? this.kind,
      quality: quality,
      logo: logo,
      language: language,
      providerId: providerId,
      providerPriority: providerPriority ?? this.providerPriority,
      headers: headers ?? this.headers,
      requiresDrm: requiresDrm ?? this.requiresDrm,
      drmLicense: drmLicense ?? this.drmLicense,
      isEmbed: isEmbed ?? this.isEmbed,
      isIptv: isIptv,
      channelName: channelName ?? this.channelName,
      embedUrl: embedUrl ?? this.embedUrl,
      embedHeaders: embedHeaders ?? this.embedHeaders,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'url': url,
    'kind': kind.name,
    'quality': quality.name,
    'logo': logo,
    'language': language,
    'providerId': providerId,
    'providerPriority': providerPriority,
    'headers': headers,
    'requiresDrm': requiresDrm,
    'drmLicense': drmLicense,
    'isEmbed': isEmbed,
    'isIptv': isIptv,
    'channelName': channelName,
    'embedUrl': embedUrl,
    'embedHeaders': embedHeaders,
  };

  factory StreamSource.fromJson(Map<String, dynamic> json) => StreamSource(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? 'Stream',
    url: json['url'] as String? ?? '',
    kind: _enum<StreamKind>(StreamKind.values, json['kind'], StreamKind.hls),
    quality: _enum<StreamQuality>(
      StreamQuality.values,
      json['quality'],
      StreamQuality.unknown,
    ),
    logo: json['logo'] as String?,
    language: json['language'] as String?,
    providerId: json['providerId'] as String? ?? 'unknown',
    providerPriority: (json['providerPriority'] as num?)?.toInt() ?? 0,
    headers:
        (json['headers'] as Map?)?.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        ) ??
        const <String, String>{},
    requiresDrm: json['requiresDrm'] as bool? ?? false,
    drmLicense: json['drmLicense'] as String?,
    isEmbed: json['isEmbed'] as bool? ?? false,
    isIptv: json['isIptv'] as bool? ?? false,
    channelName: json['channelName'] as String?,
    embedUrl: json['embedUrl'] as String?,
    embedHeaders: (json['embedHeaders'] as Map?)?.map(
      (key, value) => MapEntry(key.toString(), value.toString()),
    ),
  );

  static T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) {
    final name = raw?.toString();
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }

  @override
  List<Object?> get props => [
    id,
    name,
    url,
    kind,
    quality,
    providerId,
    providerPriority,
    requiresDrm,
    isEmbed,
    isIptv,
    embedUrl,
  ];
}
