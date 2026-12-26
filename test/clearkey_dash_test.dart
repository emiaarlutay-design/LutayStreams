import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/services/resolvers/ak47_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportzx_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/stream_resolution_service.dart';
import 'package:lutaystreams/domain/services/resolvers/webview_embed_resolver.dart';
import 'package:lutaystreams/domain/services/stream_resolver_service.dart';
import 'package:lutaystreams/features/player/backends/playback_backend.dart';

const _kid = 'f8c211f758f7b049586e2b9a7e960e6f';
const _key = '102065b427d2eac7de2e97cbaaf376b1';
const _pair = '$_kid:$_key';

String _hexOfB64Url(String value) {
  var padded = value.replaceAll('=', '');
  while (padded.length % 4 != 0) {
    padded += '=';
  }
  final bytes = base64Url.decode(padded);
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class _StubChannels implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    // Plaintext DudeTV channel file (SportzXResolver tries this first).
    return ResponseBody.fromString(
      jsonEncode(<Object?>[
        <String, Object?>{
          'title': 'WILLOW FHD',
          'type': '1',
          'api': _pair,
          'link':
              'https://otte.example.net/live/cenc.mpd'
              '|user-agent=Mozilla/5.0',
        },
        <String, Object?>{
          'title': 'SKY CRICKET FHD',
          'type': '0',
          'api': '',
          'link': 'https://sky.example.net/index.m3u8',
        },
        <String, Object?>{
          'title': 'UNKEYED DRM',
          'type': '1',
          'api': '',
          'link': 'https://drm.example.net/cenc.mpd',
        },
      ]),
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _encryptCricify(String plain) {
  final encrypter = enc.Encrypter(
    enc.AES(
      enc.Key(Uint8List.fromList(utf8.encode('3hHzxYAgSGI8/ham'))),
      mode: enc.AESMode.cbc,
    ),
  );
  return encrypter
      .encrypt(
        plain,
        iv: enc.IV(Uint8List.fromList(utf8.encode('UqCvkvjecEIz842V'))),
      )
      .base64;
}

class _PathStub implements HttpClientAdapter {
  _PathStub(this.bodies);
  final Map<String, String> bodies;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(bodies[options.uri.path] ?? '', 200);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeSportifyResolver extends SportifyResolver {
  _FakeSportifyResolver(super.api, super.endpoints);

  @override
  Future<List<StreamSource>> resolveAll(StreamSource source) async {
    return <StreamSource>[
      source.copyWith(
        id: '${source.id}:WILLOW FHD',
        name: 'WILLOW FHD',
        channelName: 'WILLOW FHD',
        url: 'https://otte.example.net/cenc.mpd',
        kind: StreamKind.dash,
        requiresDrm: true,
        drmLicense: _pair,
        isEmbed: false,
      ),
      source.copyWith(
        id: '${source.id}:SKY CRICKET FHD',
        name: 'SKY CRICKET FHD',
        channelName: 'SKY CRICKET FHD',
        url: 'https://sky.example.net/index.m3u8',
        kind: StreamKind.hls,
        isEmbed: false,
      ),
    ];
  }
}

void main() {
  test('converts a kid:key hex pair to ClearKey license JSON', () {
    final json = clearKeyJsonFromLicense(_pair);
    expect(json, isNotNull);
    final decoded = jsonDecode(json!) as Map<String, dynamic>;
    final keys = decoded['keys'] as List<dynamic>;
    expect(keys, hasLength(1));
    final entry = keys.single as Map<String, dynamic>;
    expect(entry['kty'], 'oct');
    expect(_hexOfB64Url(entry['kid'] as String), _kid);
    expect(_hexOfB64Url(entry['k'] as String), _key);
    expect(decoded['type'], 'temporary');
  });

  test('rejects unusable ClearKey pairs', () {
    expect(clearKeyJsonFromLicense(null), isNull);
    expect(clearKeyJsonFromLicense('no-colon-here'), isNull);
    expect(clearKeyJsonFromLicense('xyz:abc'), isNull);
    expect(
      clearKeyJsonFromLicense('https://licence.example.net/widevine'),
      isNull,
    );
  });

  test('ClearKey DASH sources are playable, unkeyed DRM is not', () {
    const clearKeyDash = StreamSource(
      id: 'sportzx:1:WILLOW FHD',
      name: 'WILLOW FHD',
      url: 'https://otte.example.net/live/cenc.mpd',
      kind: StreamKind.dash,
      providerId: 'sportzx',
      requiresDrm: true,
      drmLicense: _pair,
    );
    expect(clearKeyDash.hasClearKey, isTrue);
    expect(clearKeyDash.canPlayOn(supportsWebView: true), isTrue);

    const widevine = StreamSource(
      id: 'sportzx:1:WIDEVINE',
      name: 'WIDEVINE',
      url: 'https://licence.example.net/cenc.mpd',
      kind: StreamKind.dash,
      providerId: 'sportzx',
      requiresDrm: true,
      drmLicense: 'https://licence.example.net/widevine',
    );
    expect(widevine.hasClearKey, isFalse);
    expect(widevine.canPlayOn(supportsWebView: true), isFalse);

    const clearDash = StreamSource(
      id: 'iptv:dash',
      name: 'CLEAR DASH',
      url: 'https://example.net/clear/manifest.mpd',
      kind: StreamKind.dash,
      providerId: 'iptv',
    );
    expect(clearDash.canPlayOn(supportsWebView: true), isTrue);
  });

  test(
    'SportzX resolver publishes ClearKey DASH instead of dropping it',
    () async {
      final dio = Dio()..httpClientAdapter = _StubChannels();
      final resolver = SportzXResolver(ApiClient(dio: dio));
      final event = SportEvent(
        id: 'sportzx:50012',
        title: 'South Africa vs Bangladesh',
        sport: 'Cricket',
        startTime: DateTime.utc(2026, 12, 13, 16),
        sourceEventId: '50012',
        streams: const <StreamSource>[
          StreamSource(
            id: 'sportzx:50012:WILLOW FHD',
            name: 'WILLOW FHD',
            url: '',
            providerId: 'sportzx',
            channelName: 'WILLOW FHD',
          ),
          StreamSource(
            id: 'sportzx:50012:SKY CRICKET FHD',
            name: 'SKY CRICKET FHD',
            url: '',
            providerId: 'sportzx',
            channelName: 'SKY CRICKET FHD',
          ),
          StreamSource(
            id: 'sportzx:50012:UNKEYED DRM',
            name: 'UNKEYED DRM',
            url: '',
            providerId: 'sportzx',
            channelName: 'UNKEYED DRM',
          ),
        ],
      );

      final resolved = await resolver.resolve(event);

      final willow = resolved.firstWhere((s) => s.name == 'WILLOW FHD');
      expect(willow.kind, StreamKind.dash);
      expect(willow.requiresDrm, isTrue);
      expect(willow.hasClearKey, isTrue);
      expect(willow.drmLicense, _pair);
      expect(willow.url, contains('.mpd'));
      expect(willow.headers['User-Agent'], contains('Mozilla'));

      final sky = resolved.firstWhere((s) => s.name == 'SKY CRICKET FHD');
      expect(sky.kind, StreamKind.hls);
      expect(sky.requiresDrm, isFalse);
      expect(sky.url, contains('.m3u8'));

      // Unkeyed type=1 DASH stays dropped (placeholder left blank).
      final unkeyed = resolved.firstWhere((s) => s.name == 'UNKEYED DRM');
      expect(unkeyed.hasUrl, isFalse);
    },
  );

  test('Sportify resolveAll expands channels incl. ClearKey DASH', () async {
    final detail = _encryptCricify(
      jsonEncode(<Object?>[
        <String, Object?>{
          'title': 'WILLOW FHD',
          'type': '1',
          'api': _pair,
          'link': 'https://otte.example.net/cenc.mpd|user-agent=Mozilla/5.0',
        },
        <String, Object?>{
          'title': 'SKY CRICKET FHD',
          'type': '0',
          'link': 'https://sky.example.net/index.m3u8',
        },
        <String, Object?>{
          'title': 'UNKEYED',
          'type': '1',
          'api': '',
          'link': 'https://drm.example.net/cenc.mpd',
        },
      ]),
    );
    final dio = Dio()
      ..httpClientAdapter = _PathStub({'/channels/ind-aus.txt': detail});
    final api = ApiClient(dio: dio);
    final resolver = SportifyResolver(api, SportifyEndpoints(api));
    const placeholder = StreamSource(
      id: 'cricify:ind-aus',
      name: 'Cricify (Sportify)',
      url: 'cricify://ind-aus',
      kind: StreamKind.embed,
      isEmbed: true,
      providerId: 'cricify',
    );

    final all = await resolver.resolveAll(placeholder);
    expect(all, hasLength(2), reason: 'lastError=${resolver.lastError}');
    final willow = all.firstWhere((s) => s.name == 'WILLOW FHD');
    expect(willow.kind, StreamKind.dash);
    expect(willow.hasClearKey, isTrue);
    expect(willow.drmLicense, _pair);
    final sky = all.firstWhere((s) => s.name == 'SKY CRICKET FHD');
    expect(sky.kind, StreamKind.hls);
    expect(sky.url, contains('.m3u8'));

    // Single resolve picks the named channel, keeping caller naming.
    final picked = await resolver.resolve(
      placeholder.copyWith(channelName: 'WILLOW FHD'),
    );
    expect(picked, isNotNull);
    expect(picked!.kind, StreamKind.dash);
    expect(picked.url, contains('.mpd'));
    expect(picked.name, 'Cricify (Sportify)');

    // Without a channel name, single resolve prefers the first HLS.
    final firstHls = await resolver.resolve(placeholder);
    expect(firstHls, isNotNull);
    expect(firstHls!.kind, StreamKind.hls);
    expect(firstHls.url, contains('sky.example.net'));
  });

  test('batch resolution expands SportzX (API) placeholders', () async {
    final api = ApiClient(dio: Dio());
    final service = StreamResolutionService(
      dudeTv: DudeTvStreamResolver(api),
      sportzX: SportzXResolver(api),
      ak47: Ak47Resolver(api),
      sportify: _FakeSportifyResolver(api, SportifyEndpoints(api)),
      webViewProbe: WebViewEmbedProbe.instance,
    );
    final event = SportEvent(
      id: 'sportzx2_123',
      title: 'South Africa vs Bangladesh',
      sport: 'Cricket',
      startTime: DateTime.utc(2026, 12, 13, 16),
      sourceIds: const <String>['sportzx2', 'playfy'],
      streams: const <StreamSource>[
        StreamSource(
          id: 'sportzx2:123',
          name: 'SportzX (API)',
          url: 'sportzx://123',
          kind: StreamKind.embed,
          isEmbed: true,
          providerId: 'sportzx2',
          embedUrl: 'sportzx://123',
        ),
        StreamSource(
          id: 'playfy:999',
          name: 'PlayFy',
          url: 'playfy://999',
          kind: StreamKind.embed,
          isEmbed: true,
          providerId: 'playfy',
          embedUrl: 'playfy://999',
        ),
      ],
    );

    final resolved = await service.resolve(event);

    // Both sportzx2 and playfy placeholders expand to per-channel sources.
    expect(resolved, hasLength(4));
    expect(resolved.map((s) => s.name).toSet(), <String>{
      'WILLOW FHD',
      'SKY CRICKET FHD',
    });
    // The placeholder is remembered so a later switch can re-mint it.
    final willow = resolved.firstWhere(
      (s) => s.name == 'WILLOW FHD' && s.providerId == 'sportzx2',
    );
    expect(willow.embedUrl, 'sportzx://123');
    expect(willow.kind, StreamKind.dash);
    expect(willow.hasClearKey, isTrue);
  });

  test('AK47 resolveAll expands channels incl. ClearKey DASH', () async {
    final dio = Dio()
      ..httpClientAdapter = _PathStub({
        '/pro/test.txt': jsonEncode(<Object?>[
          <String, Object?>{
            'name': 'WILLOW FHD',
            'type': '1',
            'api': _pair,
            'link': 'https://otte.example.net/cenc.mpd|user-agent=Mozilla/5.0',
          },
          <String, Object?>{
            'name': 'SKY CRICKET FHD',
            'type': '0',
            'link': 'https://sky.example.net/index.m3u8',
          },
          <String, Object?>{
            'name': 'UNKEYED',
            'type': '1',
            'api': '',
            'link': 'https://drm.example.net/cenc.mpd',
          },
        ]),
      });
    final resolver = Ak47Resolver(ApiClient(dio: dio));
    const embed = StreamSource(
      id: 'ak47:pro/test.txt',
      name: 'HD',
      url: 'https://hellobabu.xyz/pro/test.txt',
      kind: StreamKind.embed,
      isEmbed: true,
      providerId: 'ak47',
      channelName: 'HD',
    );

    final all = await resolver.resolveAll(embed);
    expect(all.map((s) => s.name), <String>['WILLOW FHD', 'SKY CRICKET FHD']);
    expect(all.first.kind, StreamKind.dash);
    expect(all.first.hasClearKey, isTrue);
    expect(all.first.id, endsWith('#0'));
    expect(all.last.kind, StreamKind.hls);
    expect(all.last.id, endsWith('#1'));

    // Single resolve still honours the listing's #index convention.
    final single = await resolver.resolve(
      embed.copyWith(id: 'ak47:pro/test.txt#1'),
    );
    expect(single, isNotNull);
    expect(single!.url, contains('sky.example.net'));
  });
}
