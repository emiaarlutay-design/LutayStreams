import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/constants/app_constants.dart';
import 'package:lutaystreams/core/network/api_client.dart';

class _RedirectStub implements HttpClientAdapter {
  int calls = 0;
  String? lastHeaders;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    lastHeaders = options.headers['User-Agent']?.toString();
    if (calls == 1) {
      return ResponseBody.fromString(
        '',
        302,
        headers: <String, List<String>>{
          'location': <String>['https://cdn.example.com/final.m3u8'],
        },
      );
    }
    return ResponseBody.fromString(
      '#EXTM3U\n',
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['application/vnd.apple.mpegurl'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TimeoutOnceStub implements HttpClientAdapter {
  int calls = 0;
  final List<Duration?> timeouts = <Duration?>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    timeouts.add(options.connectTimeout);
    if (calls == 1) {
      throw DioException(
        requestOptions: options,
        error: TimeoutException('slow connect'),
        type: DioExceptionType.connectionTimeout,
      );
    }
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _PlainTextJsonStub implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '[{"id":50004,"title":"UFC"}]',
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['text/plain; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('resolveUrl follows redirects and reports the final URL', () async {
    final stub = _RedirectStub();
    final dio = Dio();
    dio.httpClientAdapter = stub;
    final client = ApiClient(dio: dio);

    final url = await client.resolveUrl(
      'https://origin.example.com/start.m3u8',
      headers: const <String, String>{'User-Agent': 'TestAgent'},
    );

    expect(url, 'https://cdn.example.com/final.m3u8');
    expect(stub.calls, 2);
    expect(stub.lastHeaders, 'TestAgent');
  });

  test('retries a connection timeout with a longer budget', () async {
    final stub = _TimeoutOnceStub();
    final dio = Dio();
    dio.httpClientAdapter = stub;
    final client = ApiClient(dio: dio);

    final data = await client.getJson('https://feeds.example.com/events.json');

    expect(data, isA<Map>().having((map) => map['ok'], 'ok', isTrue));
    expect(stub.calls, 2);
    // Dio applies BaseOptions timeouts at the transport layer, so the first
    // adapter request only reports the explicit retry budget.
    expect(stub.timeouts, <Duration?>[null, AppConstants.retryHttpTimeout]);
  });

  test(
    'getJsonList decodes JSON served as text/plain (raw.githubusercontent)',
    () async {
      final dio = Dio()..httpClientAdapter = _PlainTextJsonStub();
      final client = ApiClient(dio: dio);

      final data = await client.getJsonList(
        'https://raw.githubusercontent.example.com/events_with_channels.json',
      );

      expect(data, hasLength(1));
      expect((data.first as Map)['title'], 'UFC');
    },
  );
}
