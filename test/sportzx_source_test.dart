import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/sources/sportzx_source.dart';

class _StubAdapter implements HttpClientAdapter {
  const _StubAdapter(this.seed);

  final String seed;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.toString().contains('raw.githubusercontent.com')) {
      return ResponseBody.fromString(
        seed,
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(<String, String>{'data': '@@@'}),
      200,
      headers: const <String, List<String>>{
        'content-type': <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'falls back to the refreshed upstream catalogue when v4 decoding fails',
    () async {
      final seed = await rootBundle.loadString(
        'assets/data/sportzx_events.json',
      );
      final dio = Dio()..httpClientAdapter = _StubAdapter(seed);
      final source = SportzXEventSource(ApiClient(dio: dio));

      final events = await source.fetchEvents();

      expect(events.length, greaterThan(50));
      expect(
        events.any((event) => event.title.toLowerCase().contains(' vs ')),
        isTrue,
      );
    },
  );
}
