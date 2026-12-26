import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/utils/string_utils.dart';
import 'package:lutaystreams/data/models/sport_event.dart';
import 'package:lutaystreams/data/models/stream_source.dart';
import 'package:lutaystreams/domain/services/event_aggregation_service.dart';

SportEvent event({
  required String home,
  required String away,
  required DateTime start,
  required String provider,
}) {
  return SportEvent(
    id: '$provider:${home.replaceAll(' ', '')}',
    title: '$home vs $away',
    sport: 'Football',
    homeTeam: home,
    awayTeam: away,
    startTime: start,
    status: EventStatus.upcoming,
    streams: [
      StreamSource(
        id: '$provider:1',
        name: 'FHD',
        url: 'https://example.com/$provider.m3u8',
        quality: StreamQuality.fullHd,
        providerId: provider,
        providerPriority: 50,
      ),
    ],
    sourceIds: [provider],
  );
}

void main() {
  final start = DateTime.utc(2026, 11, 23, 20, 0);

  test('derives teams from @ separated feed titles', () {
    expect(StringUtils.teamsFromTitle('Barcelona @ Sabah FK'), (
      'Barcelona',
      'Sabah FK',
    ));
  });

  test('attaches channel-only rows to a fixture in the same window', () {
    final now = DateTime.now();
    final fixture = event(
      home: 'Nottingham Forest',
      away: 'Chelsea',
      start: now.subtract(const Duration(minutes: 20)),
      provider: 'fixture',
    );
    final channel = SportEvent(
      id: 'sktech:espn2',
      title: 'ESPN2',
      sport: 'Football',
      league: 'Football',
      startTime: now.subtract(const Duration(minutes: 15)),
      status: EventStatus.live,
      streams: [
        const StreamSource(
          id: 'sktech:espn2',
          name: 'ESPN2',
          url: 'https://shoewiki.click/abc',
          providerId: 'sktech',
          isEmbed: true,
          kind: StreamKind.embed,
        ),
      ],
      sourceIds: const ['sktech'],
    );
    final result = EventAggregationService.aggregate([fixture, channel]);
    expect(result, hasLength(1));
    expect(result.single.sourceIds, contains('sktech'));
    expect(result.single.streams.any((s) => s.providerId == 'sktech'), isTrue);
  });

  test('prefers scheduled kickoff over an early placeholder when merging', () {
    final now = DateTime.now();
    final early = event(
      home: 'Arsenal',
      away: 'Manchester City',
      start: now.subtract(const Duration(hours: 5, minutes: 22)),
      provider: 'bad',
    );
    final scheduled = event(
      home: 'Arsenal',
      away: 'Manchester City',
      start: now.subtract(const Duration(hours: 1)),
      provider: 'fixture',
    ).copyWith(endTime: now.add(const Duration(hours: 1)));
    final result = EventAggregationService.aggregate([early, scheduled]);
    expect(result, hasLength(1));
    expect(
      result.single.startTime.difference(now).inMinutes.abs(),
      lessThan(70),
    );
    expect(result.single.isLive, isTrue);
  });

  test('merges providers whose kickoff estimates differ by hours', () {
    final now = DateTime.now();
    final a = event(
      home: 'Nottingham Forest',
      away: 'Chelsea',
      start: now.add(const Duration(minutes: 30)),
      provider: 'sktech',
    );
    final b = event(
      home: 'Nottingham Forest',
      away: 'Chelsea',
      start: now.subtract(const Duration(minutes: 10)),
      provider: 'ak47',
    );
    final result = EventAggregationService.aggregate([a, b]);
    expect(result, hasLength(1));
    expect(result.single.streams, hasLength(2));
    expect(result.single.sourceIds, containsAll(['sktech', 'ak47']));
  });

  test('stale live fixtures become finished', () {
    final old = event(
      home: 'Slavia Praha',
      away: 'Villarreal',
      start: DateTime.now().subtract(const Duration(hours: 8)),
      provider: 'ak47',
    ).copyWith(status: EventStatus.live);
    final result = EventAggregationService.aggregate([old]);
    expect(result.single.status, EventStatus.finished);
  });

  test('placeholder kickoff does not outrank the real start when merging', () {
    final now = DateTime.now();
    final end = now.add(const Duration(minutes: 50));
    final placeholder = event(
      home: 'Alpha',
      away: 'Beta',
      start: now.add(const Duration(minutes: 30)),
      provider: 'cricify',
    ).copyWith(endTime: end);
    final real = event(
      home: 'Alpha',
      away: 'Beta',
      start: now.subtract(const Duration(hours: 1)),
      provider: 'damitv',
    ).copyWith(endTime: end);
    final result = EventAggregationService.aggregate([placeholder, real]);
    expect(result.single.startTime.difference(real.startTime).inSeconds, 0);
    expect(result.single.isLive, isTrue);
  });

  test('provider-reported finished status wins inside the live window', () {
    final finished = event(
      home: 'Alpha',
      away: 'Beta',
      start: DateTime.now().subtract(const Duration(minutes: 30)),
      provider: 'ak47',
    ).copyWith(status: EventStatus.finished);
    final result = EventAggregationService.aggregate([finished]);
    expect(result.single.status, EventStatus.finished);
    expect(result.single.isLive, isFalse);
  });

  test('past endTime marks the fixture finished even without FT status', () {
    final now = DateTime.now();
    final wrapped = event(
      home: 'Alpha',
      away: 'Beta',
      start: now.subtract(const Duration(hours: 2)),
      provider: 'crexify',
    ).copyWith(endTime: now.subtract(const Duration(minutes: 20)));
    final result = EventAggregationService.aggregate([wrapped]);
    expect(result.single.status, EventStatus.finished);
    expect(result.single.isLive, isFalse);
  });

  test('future fixtures stay upcoming even if a feed claims live', () {
    final future = event(
      home: 'Inter',
      away: 'Stuttgart',
      start: DateTime.now().add(const Duration(hours: 2)),
      provider: 'fixture',
    ).copyWith(status: EventStatus.live);
    final result = EventAggregationService.aggregate([future]);
    expect(result.single.status, EventStatus.upcoming);
  });

  test('deduplicates the same fixture from two providers', () {
    final result = EventAggregationService.aggregate([
      event(home: 'Arsenal', away: 'Chelsea', start: start, provider: 'a'),
      event(home: 'Chelsea', away: 'Arsenal', start: start, provider: 'b'),
    ]);

    expect(result, hasLength(1));
    expect(result.first.streams, hasLength(2));
    expect(result.first.sourceIds, containsAll(['a', 'b']));
  });

  test('keeps different fixtures at different hours separate', () {
    final result = EventAggregationService.aggregate([
      event(home: 'Arsenal', away: 'Chelsea', start: start, provider: 'a'),
      event(
        home: 'Arsenal',
        away: 'Liverpool',
        start: start.add(const Duration(hours: 3)),
        provider: 'b',
      ),
    ]);
    expect(result, hasLength(2));
  });

  test('drops generic self-match channel rows', () {
    final result = EventAggregationService.aggregate([
      event(
        home: 'Darts',
        away: 'Darts',
        start: DateTime.now().subtract(const Duration(minutes: 20)),
        provider: 'a',
      ),
    ]);
    expect(result, isEmpty);
  });

  test('drops 24/7 channel rows', () {
    final result = EventAggregationService.aggregate([
      SportEvent(
        id: 'ch',
        title: '24/7 channel',
        sport: 'Live channel',
        startTime: DateTime.now(),
        status: EventStatus.live,
      ),
      event(home: 'Arsenal', away: 'Chelsea', start: start, provider: 'a'),
    ]);
    expect(result, hasLength(1));
    expect(result.first.homeTeam, 'Arsenal');
  });

  test('derives teams from title and drops TBD-only events', () {
    final result = EventAggregationService.aggregate([
      SportEvent(
        id: 'provider:1',
        title: 'HC Tambov vs Khimik',
        sport: 'Ice Hockey',
        startTime: start,
        status: EventStatus.live,
      ),
      SportEvent(
        id: 'provider:2',
        title: 'UK Championship | Qualifying',
        sport: 'Snooker',
        homeTeam: 'TBD',
        awayTeam: 'TBD',
        startTime: start,
        status: EventStatus.live,
      ),
    ]);

    expect(result, hasLength(1));
    expect(result.first.homeTeam, 'HC Tambov');
    expect(result.first.awayTeam, 'Khimik');
  });

  test('merges differently named fixtures from different providers', () {
    final result = EventAggregationService.aggregate([
      event(
        home: 'India A',
        away: 'United Arab Emirates',
        start: start,
        provider: 'a',
      ),
      event(home: 'India A', away: 'UAE', start: start, provider: 'b'),
    ]);

    expect(result, hasLength(1));
    expect(result.first.streams, hasLength(2));
    expect(result.first.sourceIds, containsAll(['a', 'b']));
  });

  test('ranks higher quality and priority streams first', () {
    final ranked = EventAggregationService.rankStreams([
      const StreamSource(
        id: 'low',
        name: 'LOW',
        url: 'https://x',
        quality: StreamQuality.low,
      ),
      const StreamSource(
        id: 'hd',
        name: '4K',
        url: 'https://y',
        quality: StreamQuality.uhd4k,
        providerPriority: 100,
      ),
      const StreamSource(
        id: 'drm',
        name: 'DRM',
        url: 'https://z',
        quality: StreamQuality.uhd4k,
        requiresDrm: true,
      ),
    ]);

    expect(ranked.first.id, 'hd');
    expect(ranked.last.id, 'drm');
  });

  test('ranks providers in the configured order within a quality tier', () {
    StreamSource src(String provider) => StreamSource(
      id: provider,
      name: provider,
      url: 'https://x/$provider.m3u8',
      quality: StreamQuality.hd,
      providerId: provider,
    );
    final ranked = EventAggregationService.rankStreams([
      src('geesports'),
      src('cricify'),
      src('ak47'),
      src('sktech'),
      src('sportzx2'),
      src('dudetv'),
      src('playztv'),
      src('sportzx'),
    ]);

    expect(ranked.map((s) => s.providerId), <String>[
      'sportzx',
      'dudetv',
      'sktech',
      'playztv',
      'cricify',
      'sportzx2',
      'geesports',
      'ak47',
    ]);
  });
}
