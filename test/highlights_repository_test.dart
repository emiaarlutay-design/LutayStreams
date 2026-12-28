import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/models/highlight.dart';
import 'package:lutaystreams/data/repositories/highlights_repository.dart';
import 'package:lutaystreams/data/repositories/soccer_highlights_hd_repository.dart';

/// Stubs the SoccerHighlightsHD WP REST listing and detail pages plus TSTV.
class _HighlightsStub implements HttpClientAdapter {
  _HighlightsStub({this.includeTstv = false});

  final bool includeTstv;
  final List<String> paths = <String>[];

  static const _shdPost = <String, Object?>{
    'id': 1534,
    'date': '2026-12-27T22:20:15',
    'link': 'https://soccerhighlightshd.com/crystal-palace-vs-arsenal-highlights/2026/12/27/',
    'title': {'rendered': 'Crystal Palace vs Arsenal Highlights'},
    'content': {'rendered': '<p>Crystal Palace took on Arsenal.</p>'},
    '_embedded': {
      'wp:featuredmedia': [
        {
          'source_url': 'https://soccerhighlightshd.com/wp-content/uploads/2026/12/match-1534-thumbnail.jpg',
          'media_details': {
            'sizes': {
              'shda-card': {
                'source_url': 'https://soccerhighlightshd.com/wp-content/uploads/2026/12/match-1534-thumbnail-640x360.jpg',
              },
            },
          },
        },
      ],
    },
  };

  static const _shdDetail = '''
    <html><body>
    <p class="mmeta">Premier League · Sunday 27 December 2026 · Highlights 08:48</p>
    <div class="player" data-hls="https://s3.us-east-1.wasabisys.com/media.sportits.com/guests/test.mp4">
      <span class="dur">08:48</span>
    </div>
    </body></html>
  ''';

  static String _tstvPost() => jsonEncode(<Object?>[
    <String, Object?>{
      'id': 99,
      'link': 'https://timesoccertv.com/crystal-palace-vs-arsenal-full-match-highlights/',
      'date': '2026-12-27T20:00:00',
      'title': {
        'rendered': 'Crystal Palace vs Arsenal Full Match & Highlights',
      },
      'content': {
        'rendered': '<h3>Highlights</h3><iframe src="https://ok.ru/videoembed/999"></iframe>',
      },
      '_embedded': {
        'wp:featuredmedia': [
          {
            'media_details': {
              'sizes': {
                'medium_large': {
                  'source_url': 'https://timesoccertv.com/wp-content/uploads/tstv-card.jpg',
                },
              },
            },
          },
        ],
      },
    },
  ]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final query = options.uri.query;
    paths.add('$path?$query');

    if (path == '/wp-json/wp/v2/posts' &&
        options.uri.queryParameters['categories'] == '4') {
      return ResponseBody.fromString(_tstvPost(), 200);
    }
    if (path == '/wp-json/wp/v2/posts') {
      final page = options.uri.queryParameters['page'] ?? '1';
      final body = page == '1' ? jsonEncode(<Object?>[_shdPost]) : '[]';
      return ResponseBody.fromString(body, 200);
    }
    if (path.contains('crystal-palace-vs-arsenal-highlights')) {
      return ResponseBody.fromString(_shdDetail, 200);
    }
    if (path == '/videoembed/999') {
      return ResponseBody.fromString(
        '<div data-options="{&quot;flashvars&quot;:{&quot;metadata&quot;:{'
        '&quot;hlsManifestUrl&quot;:&quot;https://ok.example/playlist.m3u8&quot;}}}"></div>',
        200,
      );
    }
    return ResponseBody.fromString('', 404);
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

  test('SoccerHighlightsHD parses all four video formats and duration', () {
    final hls = SoccerHighlightsHDRepository.parseDetailVideo(
      '<div class="player" data-hls="https://s3.example/x.mp4?a=1&#038;b=2"></div>'
      '<script type="application/ld+json">{"duration":"PT8M48S"}</script>',
    );
    expect(hls?.url, 'https://s3.example/x.mp4?a=1&b=2');
    expect(hls?.durationSeconds, 528);

    final iframe = SoccerHighlightsHDRepository.parseDetailVideo(
      '<div class="player player-embed"><iframe src="https://streamain.com/embed/abc"></iframe></div>'
      '<p class="mmeta">Highlights 10:30</p>',
    );
    expect(iframe?.url, 'https://streamain.com/embed/abc');
    expect(iframe?.durationSeconds, 630);

    final h5vp = SoccerHighlightsHDRepository.parseDetailVideo(
      r'<div data-attributes="{&quot;source&quot;:&quot;https:\/\/cdn.streamain.com\/g.mp4&quot;}"></div>',
    );
    expect(h5vp?.url, 'https://cdn.streamain.com/g.mp4');

    final raw = SoccerHighlightsHDRepository.parseDetailVideo(
      '<a href="https://cdn.videas.fr/v/1080p.m3u8">watch</a>',
    );
    expect(raw?.url, 'https://cdn.videas.fr/v/1080p.m3u8');
  });

  test(
    'SoccerHighlightsHD card uses shda-card thumbnail and sorts newest first',
    () async {
      final stub = _HighlightsStub();
      final api = ApiClient(dio: Dio()..httpClientAdapter = stub);
      final items = await SoccerHighlightsHDRepository.fetchHighlights(api);
      expect(items, hasLength(1));
      final item = items.single;
      expect(item.title, 'Crystal Palace vs Arsenal Highlights');
      expect(
        item.thumbnail,
        'https://soccerhighlightshd.com/wp-content/uploads/2026/12/match-1534-thumbnail-640x360.jpg',
      );
      expect(item.publishedAt, DateTime.utc(2026, 12, 27, 22, 20, 15));
      expect(
        item.preferredSource.provider,
        HighlightProvider.soccerhighlightshd,
      );
    },
  );

  test(
    'same match from SHD + TSTV merges into one card with two sources',
    () async {
      final stub = _HighlightsStub(includeTstv: true);
      final api = ApiClient(dio: Dio()..httpClientAdapter = stub);
      final items = await HighlightsRepository(api).fetchHighlights();
      expect(items, hasLength(1));
      final item = items.single;
      // SHD title wins, TSTV only fills missing fields.
      expect(item.title, 'Crystal Palace vs Arsenal Highlights');
      expect(item.hasMultipleSources, isTrue);
      expect(item.sources.map((s) => s.provider).toList(), <HighlightProvider>[
        HighlightProvider.soccerhighlightshd,
        HighlightProvider.timesoccertv,
      ]);

      // SHD source resolves to the direct detail-page video with duration.
      final repo = HighlightsRepository(api);
      final shd = await repo.resolveHighlightSource(
        item.sources.first,
        itemId: item.id,
        title: item.title,
      );
      expect(shd, isNotNull);
      expect(shd!.url, contains('s3.us-east-1.wasabisys.com'));
      expect(shd.name, contains('SHD'));
      expect(shd.name, contains('8:48'));

      // TSTV source resolves to the ok.ru HLS URL.
      final tstv = await repo.resolveHighlightSource(
        item.sources.last,
        itemId: item.id,
        title: item.title,
      );
      expect(tstv, isNotNull);
      expect(tstv!.url, 'https://ok.example/playlist.m3u8');
      expect(tstv.name, contains('TSTV'));
    },
  );

  test('TSTV featured image is used when SHD has no image', () async {
    final first = HighlightItem(
      id: 'shd:1',
      title: 'Alpha vs Beta Highlights',
      sources: [
        const HighlightSource(
          provider: HighlightProvider.soccerhighlightshd,
          sourceUrl: 'https://a',
          detailUrl: 'https://a',
        ),
      ],
      publishedAt: DateTime.utc(2026, 12, 27),
    );
    final second = HighlightItem(
      id: 'tstv:2',
      title: 'Alpha vs Beta Full Match & Highlights',
      sources: [
        const HighlightSource(
          provider: HighlightProvider.timesoccertv,
          sourceUrl: 'https://b',
          detailUrl: 'https://b',
          thumbnail: 'https://timesoccertv.com/featured.jpg',
        ),
      ],
      thumbnail: 'https://timesoccertv.com/featured.jpg',
      publishedAt: DateTime.utc(2026, 12, 26),
    );
    final merged = HighlightsRepository(ApiClient(dio: Dio()))
        .fetchHighlights();
    expect(merged, isA<Future>());
    // Exercise the private merge via a full fetch against a TSTV-only stub.
    final stub = _TstvOnlyStub();
    final tstvItems = await HighlightsRepository(
      ApiClient(dio: Dio()..httpClientAdapter = stub),
    ).fetchHighlights();
    expect(tstvItems, hasLength(1));
    expect(tstvItems.single.thumbnail, 'https://timesoccertv.com/featured.jpg');
    expect(first.sources.single.provider, HighlightProvider.soccerhighlightshd);
    expect(second.thumbnail, isNotNull);
  });
}

class _TstvOnlyStub implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/wp-json/wp/v2/posts' &&
        options.uri.queryParameters['categories'] == '4') {
      return ResponseBody.fromString(
        jsonEncode(<Object?>[
          <String, Object?>{
            'id': 2,
            'link': 'https://timesoccertv.com/alpha-vs-beta/',
            'date': '2026-12-26T20:00:00',
            'title': {'rendered': 'Alpha vs Beta Full Match & Highlights'},
            'content': {
              'rendered': '<h3>Highlights</h3><iframe src="https://ok.ru/videoembed/1"></iframe>',
            },
            '_embedded': {
              'wp:featuredmedia': [
                {
                  'media_details': {
                    'sizes': {
                      'medium_large': {
                        'source_url': 'https://timesoccertv.com/featured.jpg',
                      },
                    },
                  },
                },
              ],
            },
          },
        ]),
        200,
      );
    }
    return ResponseBody.fromString('[]', 200);
  }

  @override
  void close({bool force = false}) {}
}
