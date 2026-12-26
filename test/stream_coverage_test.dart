import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/ak47_source.dart';
import 'package:lutaystreams/data/sources/dude_tv_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/domain/services/resolvers/ak47_resolver.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';

class _StubAdapter implements HttpClientAdapter {
  final Map<String, String Function()> responses =
      <String, String Function()>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri.toString();
    for (final entry in responses.entries) {
      if (uri.contains(entry.key) || entry.key == uri) {
        final body = entry.value();
        return ResponseBody.fromString(
          body,
          200,
          headers: const <String, List<String>>{
            'content-type': <String>['application/json'],
          },
        );
      }
    }
    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'DudeTV ingests every decoded channel from events_with_channels',
    () async {
      final stub = _StubAdapter()
        ..responses['events_with_channels.json'] = () => jsonEncode(<Object?>[
          <String, Object?>{
            'id': 50093,
            'title': 'Liverpool vs Porto',
            'cat': 'UCL',
            'eventInfo': <String, Object?>{
              'teamA': 'Liverpool',
              'teamB': 'Porto',
              'eventName': 'Liverpool FC vs FC Porto',
              'startTime': '2026/12/09 20:00:00 +0000',
              'endTime': '2026/12/09 22:06:00 +0000',
            },
            'decoded_channels': <Object?>[
              <String, Object?>{
                'title': 'TNT SPORTS FHD',
                'link': 'https://cdn.example.com/tnt.m3u8|Referer=https://example.com',
                'api': '',
                'type': '0',
              },
              <String, Object?>{
                'title': 'PPV EMBED',
                'link':
                    'https://taifood-blog.asia/embed/ucl/2026-12-09/liv-fcp',
                'api': '',
                'type': '2',
              },
              <String, Object?>{
                'title': 'DRM DASH',
                'link': 'https://cdn.example.com/cenc.mpd',
                'api': 'kid:key',
                'type': '1',
              },
            ],
          },
        ]);
      final api = ApiClient(dio: Dio()..httpClientAdapter = stub);

      final events = await DudeTvEventSource(api).fetchEvents();

      expect(events, hasLength(1));
      expect(events.first.streams, hasLength(3));
      expect(
        events.first.streams[0].url,
        'https://cdn.example.com/tnt.m3u8',
        reason: 'The pipe-delimited request headers are not part of the URL.',
      );
      expect(events.first.streams[0].headers['Referer'], 'https://example.com');
      expect(events.first.streams[0].headers['User-Agent'], contains('Dalvik'));
      expect(events.first.streams[1].isEmbed, isTrue);
      expect(events.first.streams[2].requiresDrm, isTrue);
    },
  );

  test(
    'AK47 preserves every link name and resolves the selected index',
    () async {
      final stub = _StubAdapter();
      stub.responses['events.txt'] = () => jsonEncode(<Object?>[
        <String, Object?>{
          'event': <String, Object?>{
            'teamAName': 'Alpha',
            'teamBName': 'Beta',
            'links': 'pro/one.txt',
            'link_names': <Object?>['Home', 'Away'],
            'category': 'Football',
            'start_date': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          },
        },
      ]);
      stub.responses['pro/one.txt'] = () => jsonEncode(<Object?>[
        <String, Object?>{
          'name': 'Home',
          'link': 'https://cdn.example.com/home.m3u8',
        },
        <String, Object?>{
          'name': 'Away',
          'link':
              'https://cdn.example.com/away.m3u8|Referer=https://away.example',
        },
      ]);
      final api = ApiClient(dio: Dio()..httpClientAdapter = stub);
      final events = await Ak47Source(api).fetchEvents();

      expect(events, hasLength(1));
      expect(events.first.streams, hasLength(2));
      expect(events.first.streams[0].name, 'Home');
      expect(events.first.streams[1].name, 'Away');

      final resolved = await Ak47Resolver(api).resolve(events.first.streams[1]);
      expect(resolved, isNotNull);
      expect(resolved!.url, 'https://cdn.example.com/away.m3u8');
      expect(resolved.headers['Referer'], 'https://away.example');
    },
  );

  test(
    'Sportify resolver follows tokenApi and merges stream headers',
    () async {
      final stub = _StubAdapter();
      stub.responses['pro/test.txt'] = () => jsonEncode(<Object?>[
        <String, Object?>{
          'tokenApi': 'https://api.example.com/token',
          'headers': <String, Object?>{'Referer': 'https://custom.example'},
        },
      ]);
      stub.responses['api.example.com/token'] = () =>
          jsonEncode(<String, Object?>{
            'playback_url': 'https://cdn.example.com/tokenized.m3u8',
          });
      final api = ApiClient(dio: Dio()..httpClientAdapter = stub);
      final resolver = SportifyResolver(api, SportifyEndpoints(api));
      const source = StreamSource(
        id: 'sktech:one',
        name: 'Test',
        url: 'sktech://pro/test.txt',
        providerId: 'sktech',
        isEmbed: true,
      );

      final resolved = await resolver.resolve(source);

      expect(resolved, isNotNull);
      expect(resolved!.url, 'https://cdn.example.com/tokenized.m3u8');
      expect(resolved.headers['Referer'], 'https://custom.example');
    },
  );
}
