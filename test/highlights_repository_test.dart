import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/core/network/dami_tv_proxy.dart';
import 'package:lutaystreams/data/models/highlight.dart';
import 'package:lutaystreams/data/repositories/highlights_repository.dart';

class _HoofootStub implements HttpClientAdapter {
  _HoofootStub({
    this.masterName = 'master.m3u8',
    this.binStatus = 200,
    this.includeTstv = false,
    this.homepageLinks = true,
  });

  final String masterName;
  final int binStatus;
  final bool includeTstv;
  final bool homepageLinks;

  static const String ogImage =
      'https://hoofoot.net/og/premier-league/'
      'fulham-vs-brentford-highlights-december-12-2026.png';
  static Uint8List xorBin(String live, String plainJson) {
    final key = utf8.encode('hf.lt1|$live');
    final plain = utf8.encode(plainJson);
    return Uint8List.fromList(
      List<int>.generate(
        plain.length,
        (i) => plain[i] ^ key[i % key.length] ^ ((i * 7) & 255),
      ),
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final path = uri.path;
    if (uri.host == 'lt.hoofoot.net') {
      return ResponseBody.fromBytes(
        xorBin(
          'testlive',
          jsonEncode(<String, Object?>{
            'v': 1,
            'tabs': <Object?>[
              <String, Object?>{'t': 'EXT', 'k': 'r2:VID123', 'l': 0},
              <String, Object?>{'t': 'Mini Match', 'k': 'locked1', 'l': 1},
            ],
          }),
        ),
        binStatus,
        headers: const <String, List<String>>{
          'content-type': <String>['application/octet-stream'],
        },
      );
    }
    if (uri.host == 'cdn.dailyvid.click') {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{'master': masterName, 'duration': 600}),
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json'],
        },
      );
    }
    if (path == '/api/csrf') {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{'token': '9999999999999.deadbeef'}),
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json'],
        },
      );
    }
    if (path == '/api/matches') {
      return ResponseBody.fromString(
        jsonEncode(<String, Object?>{
          'events': <Object?>[
            <String, Object?>{
              'id': '1',
              'date': '2026-12-12T15:00Z',
              'status': <String, Object?>{
                'type': <String, Object?>{'state': 'post'},
              },
              'competitions': <Object?>[
                <String, Object?>{
                  'altGameNote': 'English Premier League',
                  'competitors': <Object?>[
                    <String, Object?>{
                      'homeAway': 'home',
                      'team': <String, Object?>{
                        'displayName': 'Fulham',
                        'logo': 'https://logo.test/fulham.png',
                      },
                    },
                    <String, Object?>{
                      'homeAway': 'away',
                      'team': <String, Object?>{'displayName': 'Brentford'},
                    },
                  ],
                },
              ],
            },
          ],
        }),
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json'],
        },
      );
    }
    if (uri.host == 'hoofoot.net' && path == '/') {
      if (!homepageLinks) {
        return ResponseBody.fromString(
          '<html></html>',
          200,
          headers: const <String, List<String>>{
            'content-type': <String>['text/html'],
          },
        );
      }
      return ResponseBody.fromString(
        '<a href="/full-matches/premier-league/fulham-vs-brentford-highlights-december-12-2026/">x</a>',
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['text/html'],
        },
      );
    }
    if (path == '/full-matches/') {
      return ResponseBody.fromString(
        '<a href="/full-matches/premier-league/fulham-vs-brentford-highlights-december-12-2026/">yesterday</a>',
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['text/html'],
        },
      );
    }
    if (path.contains('/full-matches/')) {
      return ResponseBody.fromString(
        '<meta property="og:image" content="$ogImage">'
        '<div data-live="testlive"></div>',
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['text/html'],
        },
      );
    }
    if (includeTstv && path == '/wp-json/wp/v2/posts') {
      return ResponseBody.fromString(
        jsonEncode(<Object?>[
          <String, Object?>{
            'id': 44640,
            'link': 'https://timesoccertv.com/fulham-vs-brentford/',
            'date': '2026-12-12T15:00:00',
            'title': <String, Object?>{
              'rendered': 'Fulham vs Brentford Full Match & Highlights',
            },
            'content': <String, Object?>{
              'rendered':
                  '<h3>Highlights</h3>'
                  '<iframe src="https://ok.ru/videoembed/123?nochat=1"></iframe>',
            },
            '_embedded': <String, Object?>{
              'wp:featuredmedia': <Object?>[
                <String, Object?>{'source_url': 'https://img.test/tstv.jpg'},
              ],
            },
          },
        ]),
        200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json'],
        },
      );
    }
    return ResponseBody.fromString('[]', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('picks only the iframe under a Highlights heading', () {
    const html = '''
      <h2>Team A vs Team B Full Match</h2>
      <iframe src="https://example.com/full"></iframe>
      <h3>1st Half</h3>
      <iframe src="https://example.com/first-half"></iframe>
      <h3>Highlights</h3>
      <iframe src="//ok.ru/videoembed/12345?nochat=1"></iframe>
    ''';
    expect(
      HighlightsRepository.selectHighlightEmbed(
        html,
        fallbackTitle: 'Team A vs Team B Full Match and Highlights',
      ),
      'https://ok.ru/videoembed/12345?nochat=1',
    );
  });

  test('rejects posts whose only iframes are full match halves', () {
    const html = '''
      <h2>Team A vs Team B Full Match Replay Highlights</h2>
      <iframe src="https://example.com/full"></iframe>
      <h3>2nd Half</h3>
      <iframe src="https://example.com/second-half"></iframe>
    ''';
    expect(
      HighlightsRepository.selectHighlightEmbed(
        html,
        fallbackTitle: 'Team A vs Team B Full Match Replay Highlights',
      ),
      isNull,
    );
  });

  test('decodes hoofoot XOR tabs payload', () {
    final bin = _HoofootStub.xorBin(
      'match42',
      jsonEncode(<String, Object?>{
        'v': 1,
        'tabs': <Object?>[
          <String, Object?>{'t': 'S-EXT', 'k': 'r2s:sealed1', 'l': 0},
          <String, Object?>{'t': 'Full Match', 'k': 'locked', 'l': 1},
        ],
      }),
    );
    final tabs = HighlightsRepository.decodeHoofootTabs(bin, 'match42');
    expect(tabs, hasLength(2));
    expect(tabs.first['t'], 'S-EXT');
    expect(tabs.first['k'], 'r2s:sealed1');
  });

  test(
    'hoofoot listing merges and legacy token resolves to dailyvid master',
    () async {
      final dio = Dio()..httpClientAdapter = _HoofootStub();
      final repo = HighlightsRepository(ApiClient(dio: dio));

      final items = await repo.fetchHighlights();
      final hoofootItems = items
          .where(
            (item) => item.sources.any(
              (s) => s.provider == HighlightProvider.hoofoot,
            ),
          )
          .toList();
      expect(hoofootItems, hasLength(1));
      expect(hoofootItems.single.title, 'Fulham vs Brentford');
      expect(hoofootItems.single.league, 'English Premier League');
      // og:image card replaces the home-logo thumbnail.
      expect(hoofootItems.single.thumbnail, _HoofootStub.ogImage);

      final stream = await repo.resolveHighlight(hoofootItems.single);
      expect(stream, isNotNull);
      expect(
        stream!.url,
        'https://cdn.dailyvid.click/videos/VID123/master.m3u8',
      );
      expect(stream.headers['Referer'], 'https://hoofoot.net/');
      expect(stream.headers['Origin'], 'https://hoofoot.net');
      // index.json duration (600s) is appended to the source name.
      expect(stream.name, endsWith('- 10:00'));
    },
  );

  test(
    'extensionless resolved URLs are wrapped in the relay .m3u8 route',
    () async {
      final dio = Dio()..httpClientAdapter = _HoofootStub(masterName: 'master');
      final repo = HighlightsRepository(ApiClient(dio: dio));
      const item = HighlightItem(
        id: 'hoofoot:test',
        title: 'Fulham vs Brentford',
        sources: <HighlightSource>[
          HighlightSource(
            provider: HighlightProvider.hoofoot,
            sourceUrl:
                'https://hoofoot.net/full-matches/premier-league/'
                'fulham-vs-brentford-highlights-december-12-2026/',
            detailUrl:
                'https://hoofoot.net/full-matches/premier-league/'
                'fulham-vs-brentford-highlights-december-12-2026/',
          ),
        ],
      );
      try {
        final stream = await repo.resolveHighlight(item);
        expect(stream, isNotNull);
        expect(stream!.url, startsWith('http://127.0.0.1:'));
        expect(stream.url, endsWith('.m3u8'));
      } finally {
        await DamiTvProxy.instance.stop();
      }
    },
  );

  test(
    'merged thumbnail prefers the TSTV featured image over hoofoot og card',
    () async {
      final dio = Dio()..httpClientAdapter = _HoofootStub(includeTstv: true);
      final repo = HighlightsRepository(ApiClient(dio: dio));

      final items = await repo.fetchHighlights();

      expect(items, hasLength(1));
      final merged = items.single;
      expect(merged.thumbnail, 'https://img.test/tstv.jpg');
      // Title prefers Hoofoot's name over Time Soccer TV's.
      expect(merged.title, 'Fulham vs Brentford');
      expect(merged.sources.map((s) => s.provider), <HighlightProvider>[
        HighlightProvider.hoofoot,
        HighlightProvider.timesoccertv,
      ]);
      // The hoofoot source itself still carries the og card image.
      expect(merged.sources.first.thumbnail, _HoofootStub.ogImage);
    },
  );

  test(
    'hoofoot tabs 404 reports a concise reason instead of Dio text',
    () async {
      final dio = Dio()..httpClientAdapter = _HoofootStub(binStatus: 404);
      final repo = HighlightsRepository(ApiClient(dio: dio));
      const item = HighlightItem(
        id: 'hoofoot:test',
        title: 'Fulham vs Brentford',
        sources: <HighlightSource>[
          HighlightSource(
            provider: HighlightProvider.hoofoot,
            sourceUrl:
                'https://hoofoot.net/full-matches/premier-league/'
                'fulham-vs-brentford-highlights-december-12-2026/',
            detailUrl:
                'https://hoofoot.net/full-matches/premier-league/'
                'fulham-vs-brentford-highlights-december-12-2026/',
          ),
        ],
      );

      final stream = await repo.resolveHighlight(item);

      expect(stream, isNull);
      expect(repo.lastResolveError, contains('404'));
      expect(repo.lastResolveError, isNot(contains('DioException')));
    },
  );

  test('hoofoot listing keeps item on transient tabs error', () async {
    final dio = Dio()..httpClientAdapter = _HoofootStub(binStatus: 500);
    final repo = HighlightsRepository(ApiClient(dio: dio));

    final items = await repo.fetchHighlights();
    final hoofootItems = items
        .where(
          (item) =>
              item.sources.any((s) => s.provider == HighlightProvider.hoofoot),
        )
        .toList();

    expect(hoofootItems, hasLength(1));
    expect(hoofootItems.single.thumbnail, _HoofootStub.ogImage);
  });

  test('hoofoot listing drops item on definitive tabs 404', () async {
    final dio = Dio()..httpClientAdapter = _HoofootStub(binStatus: 404);
    final repo = HighlightsRepository(ApiClient(dio: dio));

    final items = await repo.fetchHighlights();
    final hoofootItems = items
        .where(
          (item) =>
              item.sources.any((s) => s.provider == HighlightProvider.hoofoot),
        )
        .toList();

    expect(hoofootItems, isEmpty);
  });

  test('hoofoot listing discovers yesterday pages from archive after homepage rollover', () async {
    final dio = Dio()..httpClientAdapter = _HoofootStub(homepageLinks: false);
    final repo = HighlightsRepository(ApiClient(dio: dio));

    final items = await repo.fetchHighlights();
    final hoofootItems = items
        .where(
          (item) =>
              item.sources.any((s) => s.provider == HighlightProvider.hoofoot),
        )
        .toList();

    expect(hoofootItems, hasLength(1));
    expect(hoofootItems.single.thumbnail, _HoofootStub.ogImage);
  });
}
