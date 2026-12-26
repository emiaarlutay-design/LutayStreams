import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/data/repositories/event_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('SportEvent survives JSON round trip for disk caching', () {
    final event = SportEvent(
      id: 'legacy:50002',
      title: 'Formula 1 - Qatar Grand Prix',
      sport: 'Motorsport',
      league: 'F1',
      homeTeam: 'VER',
      awayTeam: 'NOR',
      homeLogo: 'https://example.com/a.png',
      startTime: DateTime.utc(2026, 11, 27, 13, 30),
      status: EventStatus.upcoming,
      sourceIds: const ['legacy'],
      sourceEventId: '50002',
      streams: const [
        StreamSource(
          id: 's1',
          name: 'FHD',
          url: 'https://example.com/live.m3u8',
          quality: StreamQuality.fullHd,
          providerId: 'legacy',
          headers: <String, String>{'Referer': 'https://example.com/'},
        ),
      ],
    );

    final restored = SportEvent.fromJson(event.toJson());
    expect(restored.id, event.id);
    expect(restored.title, event.title);
    expect(restored.startTime, event.startTime);
    expect(restored.status, event.status);
    expect(restored.sourceEventId, '50002');
    expect(restored.streams.single.headers['Referer'], 'https://example.com/');
  });

  test('purged provider events never reappear from the disk cache', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final cache = EventCache(prefs);
    SportEvent retired(String provider) => SportEvent(
      id: '$provider:1',
      title: 'Removed source',
      sport: 'Football',
      startTime: DateTime.utc(2026, 12, 12),
      sourceIds: [provider],
      streams: [
        StreamSource(
          id: '$provider:1:0',
          name: 'HLS',
          url: 'https://example.com/old.m3u8',
          providerId: provider,
        ),
      ],
    );
    final current = SportEvent(
      id: 'ak47:1',
      title: 'Active source',
      sport: 'Football',
      startTime: DateTime.utc(2026, 12, 12),
      sourceIds: const ['ak47'],
      streams: const [
        StreamSource(
          id: 'ak47:1:0',
          name: 'HLS',
          url: 'https://example.com/live.m3u8',
          providerId: 'ak47',
        ),
      ],
    );

    await cache.write(<SportEvent>[
      retired('timstreams'),
      retired('ppvst'),
      retired('scorezone'),
      retired('streamfree'),
      current,
    ]);
    final restored = cache.read();

    expect(restored, hasLength(1));
    expect(restored.single.id, 'ak47:1');
  });
}
