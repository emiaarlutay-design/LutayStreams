import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/network/api_client.dart';
import 'package:lutaystreams/data/sources/m3u_playlist_source.dart';

void main() {
  const playlist = '''
#EXTM3U x-tvg-url="https://example.com/epg.xml.gz"
#EXTINF:-1 tvg-name="Sky Sports F1" tvg-logo="https://img.test/f1.png" tvg-id="SkySportsF1.uk" tvg-country="GB" group-title="Sports",Sky Sports F1 Ⓢ
https://example.com/live/f1.m3u8
#EXTINF:-1 tvg-name="ESPN" tvg-logo="https://img.test/espn.png" tvg-id="ESPN.us" group-title="Sports",ESPN HD
https://example.com/live/espn.m3u8
#EXTINF:-1 tvg-name="BBC News" tvg-id="BBCNews.uk" group-title="News",BBC News
https://example.com/live/bbc.m3u8
#EXTINF:-1 tvg-name="Some YT" group-title="Sports",Some YT Ⓨ
https://www.youtube.com/@example/live
''';

  M3uPlaylistSource makeSource({required bool sportsOnly}) {
    return M3uPlaylistSource(
      ApiClient(),
      id: 'test',
      name: 'Test',
      url: 'https://example.com/list.m3u',
      sportsOnly: sportsOnly,
    );
  }

  test('parses tvg attributes and strips quality markers', () {
    final channels = makeSource(sportsOnly: false).parse(playlist);
    expect(channels, hasLength(4));

    final first = channels.first;
    expect(first.name, 'Sky Sports F1');
    expect(first.group, 'Sports');
    expect(first.logo, 'https://img.test/f1.png');
    expect(first.tvgId, 'SkySportsF1.uk');
    expect(first.url, 'https://example.com/live/f1.m3u8');
  });

  test('derives Origin from an M3U Referer option', () {
    const withReferer = '''
#EXTM3U
#EXTVLCOPT:http-referrer=https://sportsbite.org/
#EXTVLCOPT:http-user-agent=Mozilla/5.0
#EXTINF:-1 group-title="Football",Test Match
https://sportsbite.org/selfhost/cdn/a.m3u8?cdn=1
''';
    final channel = makeSource(sportsOnly: false).parse(withReferer).single;
    expect(channel.headers['Referer'], 'https://sportsbite.org/');
    expect(channel.headers['Origin'], 'https://sportsbite.org');
  });

  test('sports-only mode drops the news channel', () {
    final channels = makeSource(sportsOnly: true).parse(playlist);
    expect(channels.any((channel) => channel.name == 'BBC News'), isFalse);
    expect(channels.any((channel) => channel.name == 'ESPN HD'), isTrue);
  });

  test('web-only streams are flagged as embeds', () {
    final channels = makeSource(sportsOnly: true).parse(playlist);
    final youtube = channels.firstWhere((channel) => channel.name == 'Some YT');
    expect(youtube.isWebOnly, isTrue);
    expect(youtube.toStreamSource().isEmbed, isTrue);
  });
}
