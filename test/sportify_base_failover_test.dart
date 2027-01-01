import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/data/sources/sportify_specs.dart';

class _SequenceAdapter implements HttpClientAdapter {
  _SequenceAdapter(this.responses);
  final Map<String, String> responses;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    final body = responses[url] ?? '';
    return ResponseBody.fromString(
      body,
      body.isEmpty ? 404 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'a 200 block page on the first base falls through to the mirror',
    () async {
      final token = File('test/fixtures/cricfy/live_events.txt')
          .readAsStringSync()
          .trim();
      final spec = SportifySpecs.byId('cricify')!;
      final blocked = 'https://cfyksbdkh144.top/${spec.eventPath}';
      final mirror = 'https://cftkhffmgf147.top/${spec.eventPath}';
      final dio = Dio()
        ..httpClientAdapter = _SequenceAdapter(<String, String>{
          blocked: '<html>safebrowse warning</html>',
          mirror: token,
        });
      final endpoints = SportifyEndpoints(ApiClient(dio: dio));
      final source = SportifySource(ApiClient(dio: dio), endpoints, spec);
      final events = await source.fetchEvents();
      expect(events, isNotEmpty);
      expect(source.lastError, isNull);
    },
  );
}
