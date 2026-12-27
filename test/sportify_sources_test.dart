import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/sources/sportify_source.dart';
import 'package:lutaystreams/data/sources/sportify_specs.dart';
import 'package:lutaystreams/domain/services/event_aggregation_service.dart';
import 'package:lutaystreams/domain/services/resolvers/sportify_resolver.dart';

class _Stub implements HttpClientAdapter {
  _Stub(this.bodies);

  final Map<String, String> bodies;
  final List<String> paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    return ResponseBody.fromString(bodies[options.uri.path] ?? '', 200);
  }

  @override
  void close({bool force = false}) {}
}

String _encrypt(String plain, String key, String iv) {
  final encrypter = enc.Encrypter(
    enc.AES(
      enc.Key(Uint8List.fromList(utf8.encode(key))),
      mode: enc.AESMode.cbc,
    ),
  );
  return encrypter
      .encrypt(plain, iv: enc.IV(Uint8List.fromList(utf8.encode(iv))))
      .base64;
}

void main() {
  test('Cricify catalogue and stream detail resolve to playable HLS', () async {
    final spec = SportifySpecs.byId('cricify')!;
    final events = jsonEncode(<dynamic>[
      <String, dynamic>{
        'slug': 'ind-aus',
        'title': 'IND vs AUS',
        'startTime': DateTime.now().toIso8601String(),
        'eventInfo': <String, dynamic>{
          'eventCat': 'Cricket',
          'teamA': 'IND',
          'teamB': 'AUS',
        },
        'formats': const <dynamic>[],
      },
    ]);
    final streams = jsonEncode(<dynamic>[
      <String, dynamic>{
        'link':
            'https://cdn.example.com/live.m3u8|Referer=https://site.example/',
        'title': 'HD',
      },
    ]);
    final stub = _Stub(<String, String>{
      '/categories/live-events.txt': _encrypt(
        events,
        '3hHzxYAgSGI8/ham',
        'UqCvkvjecEIz842V',
      ),
      '/channels/ind-aus.txt': _encrypt(
        streams,
        '3hHzxYAgSGI8/ham',
        'UqCvkvjecEIz842V',
      ),
    });
    final dio = Dio()..httpClientAdapter = stub;
    final api = ApiClient(dio: dio);
    final endpoints = SportifyEndpoints(api);
    final source = SportifySource(api, endpoints, spec);

    final parsed = await source.fetchEvents();
    expect(parsed, hasLength(1));
    expect(parsed.first.title, 'IND vs AUS');
    expect(parsed.first.streams.single.isEmbed, isTrue);

    final resolved = await SportifyResolver(
      api,
      endpoints,
    ).resolve(parsed.first.streams.single);
    expect(resolved, isNotNull);
    expect(resolved!.url, 'https://cdn.example.com/live.m3u8');
    expect(resolved.headers['Referer'], 'https://site.example/');
    expect(resolved.isEmbed, isFalse);
    expect(stub.paths, contains('/channels/ind-aus.txt'));
  });

  test('reads kickoff from eventInfo when no top-level date exists', () async {
    final spec = SportifySpecs.byId('cricify')!;
    final now = DateTime.now();
    final start = now.subtract(const Duration(hours: 1));
    final end = now.add(const Duration(hours: 1));
    String fmt(DateTime t) {
      final u = t.toUtc();
      String p(int v) => v.toString().padLeft(2, '0');
      return '${u.year}/${p(u.month)}/${p(u.day)} ${p(u.hour)}:${p(u.minute)}:${p(u.second)} +0000';
    }

    final events = jsonEncode(<dynamic>[
      <String, dynamic>{
        'slug': 'ars-bou',
        'title': 'Arsenal vs Bournemouth',
        'eventInfo': <String, dynamic>{
          'eventCat': 'Premier League',
          'teamA': 'Arsenal',
          'teamB': 'Bournemouth',
          'startTime': fmt(start),
          'endTime': fmt(end),
        },
        'formats': const <dynamic>[],
      },
    ]);
    final stub = _Stub(<String, String>{
      '/categories/live-events.txt': _encrypt(
        events,
        '3hHzxYAgSGI8/ham',
        'UqCvkvjecEIz842V',
      ),
    });
    final dio = Dio()..httpClientAdapter = stub;
    final api = ApiClient(dio: dio);
    final parsed = await SportifySource(
      api,
      SportifyEndpoints(api),
      spec,
    ).fetchEvents();

    expect(parsed, hasLength(1));
    // Not the now+30m placeholder: the real (UTC) kickoff instant is used.
    expect(
      parsed.first.startTime.difference(start).inSeconds.abs(),
      lessThan(2),
    );
    expect(parsed.first.endTime, isNotNull);
    expect(parsed.first.endTime!.difference(end).inSeconds.abs(), lessThan(2));
    final aggregated = EventAggregationService.aggregate(parsed);
    expect(aggregated.single.isLive, isTrue);
  });

  test('each provider derives its own stream detail path', () {
    expect(
      SportifySpecs.byId('cricify')!.pathResolver('cricify://ind-aus'),
      'channels/ind-aus.txt',
    );
    expect(
      SportifySpecs.byId('livxow')!.pathResolver('livxow://pro%2Fevents%2F1'),
      'pro/events/1',
    );
    expect(
      SportifySpecs.byId('playfy')!.pathResolver('playfy://12345'),
      'channels/12345.json',
    );
    expect(
      SportifySpecs.byId('playztv')!.pathResolver('playztv://pro%2Fstream.txt'),
      'pro/stream.txt',
    );
    expect(
      SportifySpecs.byId('sktech')!.pathResolver('sktech://pro/events/9'),
      'pro/events/9',
    );
    expect(
      SportifySpecs.byId('sportzx2')!.pathResolver('sportzx2:4412'),
      '4412',
    );
  });

  test('rejects placeholder stream links from upstream feeds', () async {
    final stub = _Stub(<String, String>{
      '/channels/bad.txt': '{"streamUrls":[{"link":"no_link"}]}',
    });
    final dio = Dio()..httpClientAdapter = stub;
    final api = ApiClient(dio: dio);
    final source = const StreamSource(
      id: 'bad',
      name: 'Bad',
      providerId: 'livxow',
      url: 'livxow://pro%2Fbad.txt',
      kind: StreamKind.embed,
      isEmbed: true,
    );
    final resolved = await SportifyResolver(
      api,
      SportifyEndpoints(api),
    ).resolve(source);
    expect(resolved, isNull);
  });

  test('normalises mangled feed URLs before parsing', () {
    expect(
      SportifyResolver.normalizeUrl(
        'https:////chatgpt.hereisman.net//playlist//61178//load-playlist',
      ),
      'https://chatgpt.hereisman.net/playlist/61178/load-playlist',
    );
    expect(
      SportifyResolver.normalizeUrl('//cdn.example.com/live.m3u8'),
      'https://cdn.example.com/live.m3u8',
    );
  });

  test('template end_date/end_time sets endTime so finished games leave live lists', () async {
    // Template feeds publish UTC clock times; format from UTC components
    // so the expectations hold in any device timezone.
    String fmt(DateTime t) {
      final u = t.toUtc();
      return '${u.day.toString().padLeft(2, '0')}/${u.month.toString().padLeft(2, '0')}/${u.year}';
    }

    String timeFmt(DateTime t) {
      final u = t.toUtc();
      return '${u.hour.toString().padLeft(2, '0')}:${u.minute.toString().padLeft(2, '0')}:${u.second.toString().padLeft(2, '0')}';
    }

    final now = DateTime.now();
    final start = now.subtract(const Duration(hours: 2));
    final end = now.subtract(const Duration(minutes: 20));
    final payload = jsonEncode(<dynamic>[
      <String, dynamic>{
        'event': jsonEncode(<String, dynamic>{
          'teamAName': 'Alpha',
          'teamBName': 'Beta',
          'category': 'Football',
          'date': fmt(start),
          'time': timeFmt(start),
          'end_date': fmt(end),
          'end_time': timeFmt(end),
          'links': 'pro/alpha-beta.txt',
          'link_names': <String>['HD'],
        }),
      },
    ]);
    final stub = _Stub(<String, String>{'/events.txt': payload});
    final dio = Dio()..httpClientAdapter = stub;
    final api = ApiClient(dio: dio);
    final spec = SportifySpecs.byId('livxow')!;
    final events = await SportifySource(
      api,
      SportifyEndpoints(api),
      spec,
    ).fetchEvents();

    expect(events, hasLength(1));
    expect(events.first.endTime, isNotNull);
    expect(events.first.endTime!.isAfter(events.first.startTime), isTrue);
    // Feed clock times are UTC: parsed instants must match the intended
    // instants regardless of the device timezone.
    expect(
      events.first.startTime.difference(start).inSeconds.abs(),
      lessThan(2),
    );
    expect(events.first.endTime!.difference(end).inSeconds.abs(), lessThan(2));

    final aggregated = EventAggregationService.aggregate(events);
    expect(aggregated.single.isLive, isFalse);
  });

  test('all sportify providers are independently registered', () {
    expect(SportifySpecs.all.map((spec) => spec.id).toSet(), <String>{
      'cricify',
      'livxow',
      'playfy',
      'playztv',
      'sktech',
      'sportzx2',
      'crexify',
      'geesports',
      'aksports',
    });
  });
}
