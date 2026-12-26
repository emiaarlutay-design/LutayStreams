import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/dami_tv_proxy.dart';

void main() {
  test('recognizes current and legacy DamiTV hosts', () {
    expect(DamiTvProxy.isDamiUrl('https://ondemand.st/c/x.m3u8'), isTrue);
    expect(DamiTvProxy.isDamiUrl('https://messi.damitv.st/c/x.m3u8'), isTrue);
    expect(DamiTvProxy.isDamiUrl('https://90minutes.pro/c/x.m3u8'), isTrue);
    expect(DamiTvProxy.isDamiUrl('https://example.com/c/x.m3u8'), isFalse);
  });

  test('rewrites site-host /c/ channels to the media CDN for one retry', () {
    expect(
      DamiTvProxy.alternateDamiChannelUrl(
        'https://ondemand.st/c/1ef33de5d3.m3u8?ct=TK&e=123',
      ),
      'https://messi.damitv.st/c/1ef33de5d3.m3u8?ct=TK&e=123',
    );
    expect(
      DamiTvProxy.alternateDamiChannelUrl(
        'https://messi.damitv.st/c/1ef33de5d3.m3u8?ct=TK&e=123',
      ),
      isNull,
    );
    expect(
      DamiTvProxy.alternateDamiChannelUrl(
        'https://messi.damitv.st/live-hls/channel/x/playlist.m3u8?tk=TK',
      ),
      isNull,
    );
    expect(
      DamiTvProxy.alternateDamiChannelUrl('https://example.com/c/x.m3u8?ct=TK'),
      isNull,
    );
  });

  test('parses ch-token responses for /c/ channel playlists', () {
    final expiry = DamiTvProxy.nowSeconds + 3600;
    final parsed = DamiTvProxy.parseChannelTokenJson(
      '{"tk":"opaque-channel-token","e":$expiry}',
    );
    expect(parsed?.token, 'opaque-channel-token');
    expect(parsed?.expiry, expiry);
    expect(DamiTvProxy.parseChannelTokenJson('{"tk":"expired","e":1}'), isNull);
    expect(DamiTvProxy.parseChannelTokenJson('not json'), isNull);
  });

  test(
    'reports the freshness of the token used by the last relay hop',
    () async {
      final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        request.response.headers.set(
          'Content-Type',
          'application/vnd.apple.mpegurl',
        );
        request.response.write('#EXTM3U\n#EXTINF:2.0,\nseg.ts\n');
        await request.response.close();
      });
      final proxy = DamiTvProxy.instance;
      final client = HttpClient();
      try {
        final wrapped = await proxy.wrap(
          'http://127.0.0.1:${upstream.port}/media.m3u8?tk=TK&e=$expiry',
        );
        final response = await (await client.getUrl(Uri.parse(wrapped)))
            .close();
        await response.drain<void>();
        final diagnostic = proxy.tokenDiagnostics;
        expect(diagnostic, isNotNull);
        expect(diagnostic, contains('extract-url'));
        expect(diagnostic, contains('e=$expiry'));
        expect(diagnostic, contains('remaining'));
      } finally {
        client.close();
        await proxy.stop();
        await upstream.close(force: true);
      }
    },
  );

  test(
    'wrap clears stale relay diagnostics from the previous source',
    () async {
      final proxy = DamiTvProxy.instance;
      proxy.lastError = 'stale upstream error';
      proxy.lastRequest = 'GET stale.example/x -> HTTP 502';
      proxy.lastSegment = 'segment served from cache (123 bytes)';
      proxy.lastTiming = 'r0: 10ms';
      proxy.lastFinalUrl = 'https://stale.example/x.m3u8';
      proxy.lastContentType = 'text/plain';
      try {
        await proxy.wrap('http://127.0.0.1:9/fresh.m3u8');
        expect(proxy.lastError, isNull);
        expect(proxy.lastRequest, isNull);
        expect(proxy.lastSegment, isNull);
        expect(proxy.lastTiming, isNull);
        expect(proxy.lastFinalUrl, isNull);
        expect(proxy.lastContentType, isNull);
      } finally {
        await proxy.stop();
      }
    },
  );

  test(
    'relay downgrades to HTTP when a CDN edge answers plain HTTP on 443',
    () async {
      // Several Sportify-family media hosts (red.halombarat*.space etc.)
      // answer plain HTTP on the TLS port. The relay must retry over HTTP
      // instead of surfacing WRONG_VERSION_NUMBER as a 502 to the player.
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        request.response.headers.set(
          'Content-Type',
          'application/vnd.apple.mpegurl',
        );
        request.response.write('#EXTM3U\n#EXTINF:2.0,\nseg.ts\n');
        await request.response.close();
      });
      final proxy = DamiTvProxy.instance;
      final client = HttpClient();
      try {
        final wrapped = await proxy.wrap(
          'https://127.0.0.1:${upstream.port}/media.m3u8',
        );
        final response = await (await client.getUrl(Uri.parse(wrapped)))
            .close();
        final body = await response.transform(const Utf8Decoder()).join();
        expect(response.statusCode, 200);
        expect(body, contains('#EXTM3U'));
      } finally {
        client.close();
        await proxy.stop();
        await upstream.close(force: true);
      }
    },
  );

  test('relay rewrites master and media playlists without confusing variants for segments', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      final response = request.response;
      switch (request.uri.path) {
        case '/master.m3u8':
          response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
          response.write(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nmedia.m3u8\n',
          );
        case '/media.m3u8':
          response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
          response.write(
            '#EXTM3U\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
            '#EXTINF:4,\nseg.ts\n',
          );
        case '/key.bin':
          response.headers.set('Content-Type', 'application/octet-stream');
          response.add(List<int>.filled(16, 7));
        case '/seg.ts':
          response.headers.set('Content-Type', 'video/mp2t');
          response.add(List<int>.filled(188 * 3, 0x47));
        default:
          response.statusCode = 404;
      }
      await response.close();
    });

    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/master.m3u8',
      );
      expect(wrapped, endsWith('.m3u8'));
      final masterResponse = await (await client.getUrl(Uri.parse(wrapped)))
          .close();
      final master = await utf8.decoder.bind(masterResponse).join();
      expect(master, contains('#EXT-X-STREAM-INF'));

      final variantUrl = master
          .split('\n')
          .firstWhere((line) => line.startsWith('http'));
      final mediaResponse = await (await client.getUrl(Uri.parse(variantUrl)))
          .close();
      final media = await utf8.decoder.bind(mediaResponse).join();
      expect(media, contains('URI="http://127.0.0.1:'));
      final segmentUrl = media
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .last;
      expect(segmentUrl, startsWith('http://127.0.0.1:'));
      expect(segmentUrl, endsWith('.ts'));
      expect(segmentUrl, isNot(contains('master.m3u8')));

      final segmentResponse = await (await client.getUrl(Uri.parse(segmentUrl)))
          .close();
      final segment = await segmentResponse.toList();
      expect(segment.expand((chunk) => chunk).length, 188 * 3);
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  test('ranged segment probe does not poison the cached segment', () async {
    // Regression: the preflight segment probe sends Range: bytes=0-2047.
    // The relay forwarded it upstream, aligned the 2048-byte prefix down
    // to an 1880-byte TS stub, and cached that as the segment — the
    // player's full request was then served the stub and Media3 died
    // with a source error (PlayFy/SportzX relay streams).
    final fullSegment = List<int>.filled(188 * 20, 0x47);
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/media.m3u8') {
        response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
        response.write('#EXTM3U\n#EXTINF:6.0,\nseg.ts\n');
      } else if (request.uri.path == '/seg.ts') {
        response.headers.set('Content-Type', 'video/mp2t');
        final range = request.headers.value('range');
        if (range != null && range.startsWith('bytes=0-')) {
          final end = int.tryParse(range.substring(8)) ?? 2047;
          final sliceEnd = end + 1 > fullSegment.length
              ? fullSegment.length
              : end + 1;
          final slice = fullSegment.sublist(0, sliceEnd);
          response.statusCode = 206;
          response.headers.set(
            'Content-Range',
            'bytes 0-${slice.length - 1}/${fullSegment.length}',
          );
          response.add(slice);
        } else {
          response.add(fullSegment);
        }
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });

    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/media.m3u8',
      );
      final mediaResponse = await (await client.getUrl(Uri.parse(wrapped)))
          .close();
      final media = await utf8.decoder.bind(mediaResponse).join();
      final segmentUrl = media
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.endsWith('.ts'))
          .first;

      // Preflight-style ranged probe first.
      final probeRequest = await client.getUrl(Uri.parse(segmentUrl));
      probeRequest.headers.set('Range', 'bytes=0-2047');
      final probeResponse = await probeRequest.close();
      await probeResponse.toList();

      // The full request must return the whole segment, not the prefix.
      final fullResponse = await (await client.getUrl(Uri.parse(segmentUrl)))
          .close();
      final full = (await fullResponse.toList()).expand((chunk) => chunk);
      expect(full.length, fullSegment.length);
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  test('inherits the playlist token query on same-host segments', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      request.response.headers.set(
        'Content-Type',
        'application/vnd.apple.mpegurl',
      );
      request.response.write('#EXTM3U\n#EXTINF:2.0,\nseg.ts\n');
      await request.response.close();
    });
    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/media.m3u8?tk=abc&e=42',
      );
      final response = await (await client.getUrl(Uri.parse(wrapped))).close();
      final body = await utf8.decoder.bind(response).join();
      // The segment is re-routed via the relay, which stores the token-bearing
      // upstream URL; verify the rewritten route is a localhost .ts URL.
      expect(body, contains('.ts'));
      final segmentUrl = body
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.endsWith('.ts'))
          .first;
      final segmentResponse = await (await client.getUrl(Uri.parse(segmentUrl)))
          .close();
      expect(segmentResponse.statusCode, 200);
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  Future<String> fetchText(HttpClient client, String url) async {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    return utf8.decoder.bind(response).join();
  }

  test('coalesces and short-caches rewritten manifests', () async {
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      hits++;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      request.response.headers.set(
        'Content-Type',
        'application/vnd.apple.mpegurl',
      );
      request.response.write('#EXTM3U\n#EXTINF:2.0,\nseg.ts\n');
      await request.response.close();
    });
    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/media.m3u8',
      );
      final first = await Future.wait(<Future<String>>[
        fetchText(client, wrapped),
        fetchText(client, wrapped),
      ]);
      expect(hits, 1);
      expect(first[0], first[1]);

      // A third poll inside the TTL is served from the rewritten cache.
      expect(await fetchText(client, wrapped), first.first);
      expect(hits, 1);
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  test('negative caches dead playlists briefly', () async {
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      hits++;
      request.response.statusCode = HttpStatus.notFound;
      request.response.write('gone');
      await request.response.close();
    });
    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/dead.m3u8',
      );
      final first = await (await client.getUrl(Uri.parse(wrapped))).close();
      await first.drain<void>();
      final second = await (await client.getUrl(Uri.parse(wrapped))).close();
      await second.drain<void>();
      expect(first.statusCode, HttpStatus.notFound);
      expect(second.statusCode, HttpStatus.notFound);
      expect(hits, 1);
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  test(
    'does not cache an upstream error page as a playable manifest',
    () async {
      var hits = 0;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        hits++;
        // nginx answers 403 with an HTML body but a playlist Content-Type.
        request.response.statusCode = HttpStatus.forbidden;
        request.response.headers.set(
          'Content-Type',
          'application/vnd.apple.mpegurl',
        );
        request.response.write('<html><h1>403 Forbidden</h1></html>');
        await request.response.close();
      });
      final proxy = DamiTvProxy.instance;
      final client = HttpClient();
      try {
        final wrapped = await proxy.wrap(
          'http://127.0.0.1:${upstream.port}/blocked.m3u8',
        );
        final first = await (await client.getUrl(Uri.parse(wrapped))).close();
        await first.drain<void>();
        final second = await (await client.getUrl(Uri.parse(wrapped))).close();
        await second.drain<void>();
        expect(first.statusCode, HttpStatus.forbidden);
        expect(second.statusCode, HttpStatus.forbidden);
        expect(hits, 2);
        expect(proxy.lastError, contains('HTTP 403'));
        expect(proxy.lastRequest, isNot(contains('manifest cache hit')));
      } finally {
        client.close();
        await proxy.stop();
        await upstream.close(force: true);
      }
    },
  );

  test('does not memoize upstream error bodies as segments', () async {
    var segmentHits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      if (request.uri.path.endsWith('.m3u8')) {
        request.response.headers.set(
          'Content-Type',
          'application/vnd.apple.mpegurl',
        );
        request.response.write('#EXTM3U\n#EXTINF:2.0,\nseg.ts\n');
      } else {
        segmentHits++;
        request.response.statusCode = HttpStatus.forbidden;
        request.response.write('forbidden');
      }
      await request.response.close();
    });
    final proxy = DamiTvProxy.instance;
    final client = HttpClient();
    try {
      final wrapped = await proxy.wrap(
        'http://127.0.0.1:${upstream.port}/media.m3u8',
      );
      final playlist = await fetchText(client, wrapped);
      final segmentUrl = playlist
          .split('\n')
          .map((line) => line.trim())
          .firstWhere((line) => line.endsWith('.ts'));
      final first = await (await client.getUrl(Uri.parse(segmentUrl))).close();
      await utf8.decoder.bind(first).join();
      final second = await (await client.getUrl(Uri.parse(segmentUrl))).close();
      await utf8.decoder.bind(second).join();
      expect(first.statusCode, HttpStatus.forbidden);
      expect(second.statusCode, HttpStatus.forbidden);
      // Each poll re-fetches upstream (Dart then WebView fallback) and the
      // diagnostic must say the error body was not memoized.
      expect(segmentHits, greaterThanOrEqualTo(2));
      expect(proxy.lastSegment, contains('body not cached'));
    } finally {
      client.close();
      await proxy.stop();
      await upstream.close(force: true);
    }
  });

  test(
    'uses byte-range for TikTok-cloaked segments instead of proxying them',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        if (request.uri.path.endsWith('.m3u8')) {
          request.response.headers.set(
            'Content-Type',
            'application/vnd.apple.mpegurl',
          );
          request.response.write(
            '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:2.0,\n'
            'https://p16-common-sign.tiktokcdn-us.com/abc/image\n',
          );
        }
        await request.response.close();
      });
      final proxy = DamiTvProxy.instance;
      final client = HttpClient();
      try {
        final wrapped = await proxy.wrap(
          'http://127.0.0.1:${upstream.port}/media.m3u8',
        );
        final response = await (await client.getUrl(Uri.parse(wrapped)))
            .close();
        final body = await utf8.decoder.bind(response).join();
        expect(body, contains('#EXT-X-VERSION:4'));
        expect(body, contains('#EXT-X-BYTERANGE:'));
        expect(body, contains('tiktokcdn-us.com'));
        expect(body, isNot(contains('127.0.0.1')));
      } finally {
        client.close();
        await proxy.stop();
        await upstream.close(force: true);
      }
    },
  );

  test('recovers MPEG-TS from a KWP1-wrapped segment', () {
    // KWP1 magic + big-endian length, then an MPEG-TS sync at offset 8.
    final bytes = List<int>.filled(400, 0x00)
      ..setRange(0, 4, <int>[0x4b, 0x57, 0x50, 0x31])
      ..[4] = 0
      ..[5] = 0
      ..[6] = 0
      ..[7] = 8
      ..[8] = 0x47
      ..[196] = 0x47
      ..[384] = 0x47;
    final decoded = DamiTvProxy.decodeSegment(bytes);
    expect(decoded, isNotNull);
    expect(decoded!.length, 376);
    expect(decoded.length % 188, 0);
    expect(decoded.first, 0x47);
  });

  List<int> u32le(int value) => <int>[
    value & 0xff,
    (value >> 8) & 0xff,
    (value >> 16) & 0xff,
    (value >> 24) & 0xff,
  ];

  List<int> u32be(int value) => <int>[
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ];

  List<int> makeTs(int packets) =>
      List<int>.generate(packets * 188, (i) => i % 188 == 0 ? 0x47 : 0x11);

  test('unwraps MPEG-TS appended after a RIFF/WEBP container', () {
    final ts = makeTs(2);
    final wrapper = <int>[
      ...utf8.encode('RIFF'),
      ...u32le(8),
      ...utf8.encode('WEBP'),
      0,
      0,
      0,
      0,
    ];
    final decoded = DamiTvProxy.decodeSegment(<int>[...wrapper, ...ts]);
    expect(decoded, isNotNull);
    expect(decoded!.length, 376);
    expect(decoded.first, 0x47);
  });

  test('unwraps MPEG-TS hidden in a WEBP EXIF chunk', () {
    final ts = makeTs(2);
    final wrapper = <int>[
      ...utf8.encode('RIFF'),
      ...u32le(4 + 8 + ts.length),
      ...utf8.encode('WEBP'),
      ...utf8.encode('EXIF'),
      ...u32le(ts.length),
    ];
    final decoded = DamiTvProxy.decodeSegment(<int>[...wrapper, ...ts]);
    expect(decoded, isNotNull);
    expect(decoded!.length, 376);
    expect(decoded.first, 0x47);
  });

  test('unwraps a TIKTIKPX payload beyond the old 64 KB scan window', () {
    const width = 512;
    const height = 70;
    const stride = width * 3;
    final pixels = List<int>.filled(height * (stride + 1), 0);
    // Filter type 0 for every PNG scanline.
    for (var y = 0; y < height; y++) {
      pixels[y * (stride + 1)] = 0;
    }
    final marker = utf8.encode('TIKTIKPX');
    const markerAt = 98369;
    for (var i = 0; i < marker.length; i++) {
      pixels[markerAt + i] = marker[i];
    }
    // The CDN's pseudo-gzip preamble is followed directly by TS packets.
    for (var packet = 0; packet < 3; packet++) {
      pixels[markerAt + 27 + packet * 188] = 0x47;
    }
    List<int> chunk(String type, List<int> data) => <int>[
      (data.length >> 24) & 0xff,
      (data.length >> 16) & 0xff,
      (data.length >> 8) & 0xff,
      data.length & 0xff,
      ...utf8.encode(type),
      ...data,
      0,
      0,
      0,
      0,
    ];
    final ihdr = <int>[...u32be(width), ...u32be(height), 8, 2, 0, 0, 0];
    final png = <int>[
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      ...chunk('IHDR', ihdr),
      ...chunk('IDAT', zlib.encode(pixels)),
      ...chunk('IEND', const <int>[]),
    ];

    final decoded = DamiTvProxy.decodeSegment(png);
    expect(decoded, isNotNull);
    expect(decoded!.first, 0x47);
    expect(decoded.length >= 3 * 188, isTrue);
  });

  test('floors unwrapped segments to whole 188-byte TS packets', () {
    // Three valid packets plus trailing padding bytes that a decompressed
    // smuggled payload can carry.
    final bytes = <int>[...makeTs(3), for (var i = 0; i < 50; i++) 0x00];
    final decoded = DamiTvProxy.decodeSegment(bytes);
    expect(decoded, isNotNull);
    expect(decoded!.length % 188, 0);
    expect(decoded.length, 3 * 188);
  });
}
