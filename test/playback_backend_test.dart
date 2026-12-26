import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/features/player/backends/playback_backend.dart';

void main() {
  test('defaults to the Better Player backend', () {
    expect(
      const DefaultPlaybackBackendFactory().create(),
      isA<BetterPlaybackBackend>(),
    );
  });

  test('honors an explicit opt-out back to video_player', () {
    expect(
      const DefaultPlaybackBackendFactory(preferBetter: false).create(),
      isA<VideoPlaybackBackend>(),
    );
  });

  test('respects explicit backend overrides', () {
    expect(
      const DefaultPlaybackBackendFactory(forceBetter: true).create(),
      isA<BetterPlaybackBackend>(),
    );
    expect(
      const DefaultPlaybackBackendFactory(forceVideo: true).create(),
      isA<VideoPlaybackBackend>(),
    );
  });

  test('backends can be disposed before opening without platform calls', () {
    for (final backend in <PlaybackBackend>[
      VideoPlaybackBackend(),
      BetterPlaybackBackend(),
    ]) {
      backend.dispose();
      expect(backend.isInitialized, isFalse);
      expect(backend.isPlaying, isFalse);
      expect(backend.position, Duration.zero);
    }
  });

  test('setMixWithOthers is safe before opening (no engine yet)', () {
    for (final backend in <PlaybackBackend>[
      VideoPlaybackBackend(),
      BetterPlaybackBackend(),
    ]) {
      backend.setMixWithOthers(true);
      backend.setMixWithOthers(false);
      backend.dispose();
    }
  });

  test('disposing a backend closes its event stream', () async {
    for (final backend in <PlaybackBackend>[
      VideoPlaybackBackend(),
      BetterPlaybackBackend(),
    ]) {
      final done = expectLater(backend.events, emitsDone);
      backend.dispose();
      await done;
    }
  });
}
