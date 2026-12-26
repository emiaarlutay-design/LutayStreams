import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/core/network/stream_preflight.dart';
import 'package:lutaystreams/data/models/stream_source.dart';

ResponseBody _resp(
  String body,
  int status, {
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(body, status, headers: headers);

class _SequenceStub implements HttpClientAdapter {
  _SequenceStub(this.responses);

  /// Factory per call: a Dio ResponseBody's stream can only be read once.
  final List<ResponseBody Function()> responses;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final index = requests.length - 1;
    final body = index < responses.length ? index : responses.length - 1;
    return responses[body]();
  }

  @override
  void close({bool force = false}) {}

  List<ResponseBody Function()> sequence(List<ResponseBody Function()> items) =>
      items;
}

const String _master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000
https://cdn.example.com/low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000
https://cdn.example.com/high.m3u8
''';

const String _media = '#EXTM3U\n#EXTINF:4,\nseg.ts\n';

StreamSource _source() => const StreamSource(
  id: 's1',
  name: 'Test',
  providerId: 'test',
  url: 'https://cdn.example.com/master.m3u8',
  kind: StreamKind.hls,
  headers: <String, String>{
    'User-Agent': 'TestAgent',
    'Referer': 'https://stale.example/',
  },
);

void main() {
  test(
    'repairs a 403 with the final URL origin and picks a working variant',
    () async {
      final stub = _SequenceStub(<ResponseBody Function()>[
        () => _resp('nginx 403', 403),
        () => _resp(_master, 200),
        () => _resp(_media, 200),
      ]);
      final dio = Dio()..httpClientAdapter = stub;
      final result = await StreamPreflight(ApiClient(dio: dio))
          .inspect(_source());

      expect(result.ok, isTrue);
      expect(result.url, 'https://cdn.example.com/high.m3u8');
      expect(result.headers['Referer'], 'https://cdn.example.com/');
      expect(result.headers['Origin'], 'https://cdn.example.com');
      expect(stub.requests[1].headers['Referer'], 'https://cdn.example.com/');
      expect(result.detail, contains('HTTP 403'));
      expect(result.detail, contains('variant high.m3u8: HTTP 200'));
      expect(result.detail, contains('first segment: HTTP 200'));
    },
  );

  test('rejects a 200 that returns an HTML player page', () async {
    final stub = _SequenceStub(<ResponseBody Function()>[
      () => _resp('<html><video></video></html>', 200),
      () => _resp('<html><video></video></html>', 200),
      () => _resp('<html><video></video></html>', 200),
      () => _resp('<html><video></video></html>', 200),
      () => _resp('<html><video></video></html>', 200),
    ]);
    final dio = Dio()..httpClientAdapter = stub;
    final result = await StreamPreflight(ApiClient(dio: dio))
        .inspect(_source());

    expect(result.ok, isFalse);
    expect(result.detail, contains('HTML/JSON'));
  });

  test('skips non-playlist URLs without fetching them', () async {
    final stub = _SequenceStub(<ResponseBody Function()>[]);
    final dio = Dio()..httpClientAdapter = stub;
    final source = _source().copyWith(url: 'https://cdn.example.com/a.mp4');
    final result = await StreamPreflight(ApiClient(dio: dio)).inspect(source);

    expect(result.ok, isTrue);
    expect(stub.requests, isEmpty);
  });

  test('collects cookies across redirects for segment requests', () async {
    final stub = _SequenceStub(<ResponseBody Function()>[
      () => _resp(
        '',
        302,
        headers: <String, List<String>>{
          'location': <String>['https://cdn.example.com/final.m3u8'],
          'set-cookie': <String>['sid=first; Path=/; HttpOnly'],
        },
      ),
      () => _resp(
        _media,
        200,
        headers: <String, List<String>>{
          'set-cookie': <String>['token=second; Path=/'],
        },
      ),
    ]);
    final dio = Dio()..httpClientAdapter = stub;
    final result = await StreamPreflight(ApiClient(dio: dio))
        .inspect(_source());

    expect(result.ok, isTrue);
    expect(result.url, 'https://cdn.example.com/final.m3u8');
    expect(result.headers['Cookie'], contains('sid=first'));
    expect(result.headers['Cookie'], contains('token=second'));
  });

  test('rejects headers when the first segment is forbidden', () async {
    final stub = _SequenceStub(<ResponseBody Function()>[
      () => _resp(_media, 200),
      () => _resp('403', 403),
      () => _resp(_media, 200),
      () => _resp(_media, 200),
    ]);
    final dio = Dio()..httpClientAdapter = stub;
    final result = await StreamPreflight(ApiClient(dio: dio))
        .inspect(_source());

    expect(result.ok, isTrue);
    expect(result.detail, contains('first segment: HTTP 403'));
    expect(result.headers['User-Agent'], contains('Mozilla/5.0'));
  });

  test(
    'keeps the master URL when the picked variant path has no .m3u8 extension',
    () async {
      const vkMaster = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5000000
video/
#EXT-X-STREAM-INF:BANDWIDTH=800000
low.m3u8
''';
      final stub = _SequenceStub(<ResponseBody Function()>[
        () => _resp(vkMaster, 200),
        () => _resp(_media, 200),
        () => _resp(
          'TS',
          200,
          headers: const <String, List<String>>{
            'content-type': <String>['video/MP2T'],
          },
        ),
      ]);
      final dio = Dio()..httpClientAdapter = stub;
      final source = _source().copyWith(
        url: 'https://cdn.example.com/video.m3u8?cmd=videoPlayerCdn',
      );
      final result = await StreamPreflight(ApiClient(dio: dio)).inspect(source);

      expect(result.ok, isTrue);
      expect(
        result.url,
        'https://cdn.example.com/video.m3u8?cmd=videoPlayerCdn',
      );
    },
  );

  test('variant URLs are ordered by bandwidth', () {
    final urls = StreamPreflight.variantUrls(
      _master,
      'https://cdn.example.com/master.m3u8',
    );
    expect(urls, <String>[
      'https://cdn.example.com/high.m3u8',
      'https://cdn.example.com/low.m3u8',
    ]);
  });
}
