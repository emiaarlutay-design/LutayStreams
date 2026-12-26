import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/core/utils/player_diagnostics.dart';

void main() {
  setUp(PlayerDiagnostics.clear);

  test('explains generic ExoPlayer source errors', () {
    PlayerDiagnostics.record(
      provider: 'highlight',
      name: 'Inter vs Stuttgart',
      url: 'https://cdn.example.com/hls/master.m3u8?token=abc',
      headers: const <String, String>{'User-Agent': 'Mozilla/5.0'},
      error:
          'PlatformException(VideoError, Video player had error '
          'androidx.media3.exoplayer.ExoPlaybackException: Source error)',
    );

    final text = PlayerDiagnostics.describeLatest();
    expect(text, contains('Source: highlight'));
    expect(text, contains('cdn.example.com/hls/master.m3u8'));
    expect(text, contains('expired token'));
    expect(text, contains('User-Agent'));
    expect(PlayerDiagnostics.failures, hasLength(1));
  });

  test('maps 403 and encrypted errors to actionable messages', () {
    PlayerDiagnostics.record(
      provider: 'sportzx',
      name: 'Test',
      url: 'https://cdn.example.com/a.m3u8',
      headers: const <String, String>{'Referer': 'https://example.com/'},
      error: 'Video player had error 403 Forbidden',
    );
    expect(PlayerDiagnostics.describeLatest(), contains('Referer/Origin'));

    PlayerDiagnostics.record(
      provider: 'sportzx',
      name: 'Test',
      url: 'https://cdn.example.com/a.mpd',
      headers: const <String, String>{},
      error: 'Video player had error ClearKey DRM failure',
    );
    expect(PlayerDiagnostics.describeLatest(), contains('encrypted'));
    expect(PlayerDiagnostics.failures, hasLength(2));
  });

  test('exports a copyable log', () {
    PlayerDiagnostics.record(
      provider: 'test',
      name: 'Match',
      url: 'https://example.com/a.m3u8',
      headers: const <String, String>{'Referer': 'https://example.com/'},
      error: 'Source error',
    );
    final exported = PlayerDiagnostics.export();
    expect(exported, contains('"provider":"test"'));
    expect(exported, contains('https://example.com/a.m3u8'));
  });

  test('exports stage, timing, source identity and network diagnosis', () {
    PlayerDiagnostics.record(
      provider: 'sportzx',
      name: 'PARAMOUNT+ HD',
      url: 'https://cdn.example.com/master.m3u8',
      headers: const <String, String>{'User-Agent': 'Dalvik/2.1.0'},
      error: 'WRONG_VERSION_NUMBER while requesting SafeBrowse endpoint',
      eventId: 'sportzx:50010',
      sourceId: 'sportzx:50010:0',
      stage: 'playlist-preflight',
      attempt: 'source headers',
      backend: 'BetterPlaybackBackend',
      elapsedMs: 1234,
      stackTrace: StackTrace.current,
    );

    final latest = PlayerDiagnostics.failures.single;
    expect(latest.eventId, 'sportzx:50010');
    expect(latest.sourceId, 'sportzx:50010:0');
    expect(latest.stage, 'playlist-preflight');
    expect(latest.elapsedMs, 1234);
    expect(latest.full, contains('SafeBrowse'));
    expect(latest.full, contains('1234ms'));
    expect(PlayerDiagnostics.export(), contains('"stackTrace"'));
  });

  test('caps history at the configured limit', () {
    for (var i = 0; i < PlayerDiagnostics.maxEntries + 5; i++) {
      PlayerDiagnostics.record(
        provider: 'test',
        name: 'Stream $i',
        url: 'https://example.com/$i.m3u8',
        headers: const <String, String>{},
        error: 'failure $i',
      );
    }
    expect(PlayerDiagnostics.failures, hasLength(PlayerDiagnostics.maxEntries));
    expect(
      PlayerDiagnostics.failures.first.name,
      'Stream ${PlayerDiagnostics.maxEntries + 4}',
    );
  });
}
