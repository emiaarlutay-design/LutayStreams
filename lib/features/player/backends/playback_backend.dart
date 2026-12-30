import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:better_player/better_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart' hide VideoFormat;

/// What the player screen needs from a playback engine, independent of which
/// plugin implements it. Better Player covers Android/iOS/desktop/web; the
/// video_player implementation is the Tizen fallback and rollout safety net.
enum PlaybackEventKind {
  initialized,
  error,
  bufferingStart,
  bufferingEnd,
  finished,
}

class PlaybackEvent {
  const PlaybackEvent(this.kind, {this.message});

  final PlaybackEventKind kind;
  final String? message;
}

/// Converts a feed ClearKey pair (`kid:key`, hex) into the ClearKey license
/// JSON ExoPlayer's LocalMediaDrmCallback expects. Returns null when the
/// pair is not usable hex — callers treat that as "cannot decrypt".
String? clearKeyJsonFromLicense(String? license) {
  if (license == null) return null;
  final trimmed = license.trim();
  if (trimmed.startsWith('{')) return trimmed;
  final separator = trimmed.indexOf(':');
  if (separator <= 0) return null;
  String? encodeHex(String hex) {
    final clean = hex.replaceAll('-', '').replaceAll(' ', '').trim();
    if (clean.length < 32 || clean.length.isOdd) return null;
    try {
      final bytes = Uint8List(clean.length ~/ 2);
      for (var i = 0; i < clean.length; i += 2) {
        bytes[i ~/ 2] = int.parse(clean.substring(i, i + 2), radix: 16);
      }
      return base64Url.encode(bytes).replaceAll('=', '');
    } catch (_) {
      return null;
    }
  }

  final kid = encodeHex(trimmed.substring(0, separator));
  final key = encodeHex(trimmed.substring(separator + 1));
  if (kid == null || key == null) return null;
  return jsonEncode(<String, Object?>{
    'keys': <Object?>[
      <String, String>{'kty': 'oct', 'kid': kid, 'k': key},
    ],
    'type': 'temporary',
  });
}

abstract class PlaybackBackend {
  /// Opens [url] and completes once the engine reports it is initialized.
  /// Throws when the engine reports an error while opening. [clearKeyJson]
  /// (see [clearKeyJsonFromLicense]) enables ClearKey DASH playback on
  /// backends that support it.
  Future<void> open(
    String url, {
    required Map<String, String> headers,
    bool live = false,
    String? clearKeyJson,
    bool mixWithOthers = false,
    double volume = 1.0,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> setVolume(double volume);

  /// When true, this backend does not take audio focus from other players
  /// (Multiview panes): every pane can keep playing, audibility is governed
  /// by [setVolume] alone instead of ExoPlayer pausing focus losers.
  void setMixWithOthers(bool mix);
  Future<void> seekBy(Duration delta);
  Future<void> seekTo(Duration position);

  bool get isInitialized;
  bool get isPlaying;
  Duration get position;
  Duration? get duration;
  double get aspectRatio;
  String? get errorDescription;

  /// Controls-free texture view. The screen owns all visible UI.
  Widget buildView();

  Stream<PlaybackEvent> get events;

  void dispose();
}

final class BetterPlaybackBackend implements PlaybackBackend {
  BetterPlaybackBackend();

  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();
  BetterPlayerController? _controller;
  void Function(PlayerEvent)? _listener;
  Completer<void>? _pendingReady;

  void _emit(PlaybackEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Future<void> open(
    String url, {
    required Map<String, String> headers,
    bool live = false,
    String? clearKeyJson,
    bool mixWithOthers = false,
    double volume = 1.0,
  }) async {
    // Tear down the previous controller but keep the event stream alive: this
    // backend instance may be reopened while its listener still subscribes.
    _teardown();
    final ready = Completer<void>();
    _pendingReady = ready;
    // A dispose mid-open completes this with an error before open() reaches
    // its await; mark it handled so that cannot surface as an unhandled
    // async error (awaiters still receive the error via the timeout chain).
    ready.future.ignore();
    final controller = BetterPlayerController(
      const PlayerConfiguration(
        autoPlay: false,
        handleLifecycle: false,
        fit: BoxFit.cover,
        autoDispose: true,
      ),
      betterPlayerDataSource: PlayerDataSource.network(
        url,
        headers: headers,
        liveStream: live,
        videoFormat: clearKeyJson != null ? VideoFormat.dash : null,
        drmConfiguration: clearKeyJson == null
            ? null
            : DrmConfiguration(clearKey: clearKeyJson),
      ),
    );
    void listener(PlayerEvent event) {
      switch (event.betterPlayerEventType) {
        case PlayerEventType.initialized:
          if (!ready.isCompleted) ready.complete();
          _emit(const PlaybackEvent(PlaybackEventKind.initialized));
        case PlayerEventType.exception:
          final message =
              event.parameters?['exception']?.toString() ??
              controller.playerValue?.errorDescription ??
              'Playback failed';
          if (!ready.isCompleted) ready.completeError(Exception(message));
          _emit(PlaybackEvent(PlaybackEventKind.error, message: message));
        case PlayerEventType.bufferingStart:
          _emit(const PlaybackEvent(PlaybackEventKind.bufferingStart));
        case PlayerEventType.bufferingEnd:
          _emit(const PlaybackEvent(PlaybackEventKind.bufferingEnd));
        case PlayerEventType.finished:
          _emit(const PlaybackEvent(PlaybackEventKind.finished));
        default:
          break;
      }
    }

    _listener = listener;
    _controller = controller;
    controller.addEventsListener(listener);
    // Apply audio attributes and volume before the first play(): otherwise
    // ExoPlayer takes audio focus at full volume and can pause sibling panes
    // before Multiview's mix/volume settings are applied.
    try {
      if (mixWithOthers) controller.setMixWithOthers(true);
      controller.setVolume(volume.clamp(0.0, 1.0));
    } catch (_) {}
    // A fast/cached source can fail before the listener is attached. Check the
    // engine snapshot as well, otherwise open() hangs until the timeout.
    final snapshot = controller.playerValue;
    if (snapshot?.hasError == true) {
      final message = snapshot?.errorDescription ?? 'Playback failed';
      if (!ready.isCompleted) ready.completeError(Exception(message));
    } else if (controller.isInitialized && !ready.isCompleted) {
      ready.complete();
    }
    // HLS engines commonly need play() before they start loading media. Waiting
    // for "initialized" first can deadlock, hence the 30s timeout in the logs.
    await controller.play();
    try {
      // A slow first segment must not be reported as a source failure: the
      // initialized/exception events below drive the rest of the lifecycle.
      await ready.future.timeout(const Duration(seconds: 15), onTimeout: () {});
    } finally {
      if (identical(_pendingReady, ready)) _pendingReady = null;
    }
  }

  @override
  Future<void> play() => _controller?.play() ?? Future<void>.value();

  @override
  Future<void> pause() => _controller?.pause() ?? Future<void>.value();

  @override
  Future<void> setVolume(double volume) =>
      _controller?.setVolume(volume) ?? Future<void>.value();

  @override
  void setMixWithOthers(bool mix) {
    // No engine yet (or already disposed): nothing to mix. The engine
    // throws StateError when touched before setup, so guard it here.
    try {
      _controller?.setMixWithOthers(mix);
    } catch (_) {}
  }

  @override
  Future<void> seekBy(Duration delta) async {
    final controller = _controller;
    if (controller == null || !isInitialized) return;
    await seekTo(position + delta);
  }

  @override
  Future<void> seekTo(Duration targetPosition) async {
    final controller = _controller;
    if (controller == null || !isInitialized) return;
    await controller.seekTo(
      Duration(milliseconds: targetPosition.inMilliseconds.clamp(0, 1 << 31)),
    );
  }

  @override
  bool get isInitialized => _controller?.isVideoInitialized() ?? false;

  @override
  bool get isPlaying => _controller?.isPlaying() ?? false;

  @override
  Duration get position => _controller?.playerValue?.position ?? Duration.zero;

  @override
  Duration? get duration => _controller?.playerValue?.duration;

  @override
  double get aspectRatio => _controller?.playerValue?.aspectRatio ?? 16 / 9;

  @override
  String? get errorDescription => _controller?.playerValue?.errorDescription;

  @override
  Widget buildView() => _controller?.buildVideoPlayerView() ?? const SizedBox();

  void _teardown() {
    // A concurrent source open disposes this backend mid-open. Without this,
    // open() waits for an "initialized" event that can never arrive.
    final pending = _pendingReady;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(StateError('playback backend replaced'));
    }
    _pendingReady = null;
    final controller = _controller;
    final listener = _listener;
    if (controller != null) {
      if (listener != null) controller.removeEventsListener(listener);
      // Disposal must never throw back into widget teardown / source
      // switching (e.g. a platform implementation that is unavailable).
      try {
        controller.dispose();
      } catch (_) {}
    }
    _controller = null;
    _listener = null;
  }

  @override
  void dispose() {
    _teardown();
    // open() reuses this stream, so only the final dispose may close it.
    if (!_events.isClosed) _events.close();
  }
}

final class VideoPlaybackBackend implements PlaybackBackend {
  VideoPlaybackBackend();

  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();
  VideoPlayerController? _controller;
  bool _errorReported = false;

  void _emit(PlaybackEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Future<void> open(
    String url, {
    required Map<String, String> headers,
    bool live = false,
    String? clearKeyJson,
    bool mixWithOthers = false,
    double volume = 1.0,
  }) async {
    // The video_player fallback cannot run a ClearKey session; the open
    // will fail at the decrypt step and the player fails over to the next
    // source.
    if (clearKeyJson != null && kDebugMode) {
      debugPrint('ClearKey DASH unsupported by VideoPlaybackBackend');
    }
    _teardown();
    _errorReported = false;
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: headers,
    );
    _controller = controller;
    controller.addListener(_onChange);
    // initialize() normally throws on failure, but a stalled platform call
    // would otherwise hang this source forever with no retry.
    await controller.initialize().timeout(const Duration(seconds: 20));
  }

  void _onChange() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.hasError && !_errorReported) {
      _errorReported = true;
      _emit(
        PlaybackEvent(
          PlaybackEventKind.error,
          message: controller.value.errorDescription ?? 'Playback failed',
        ),
      );
    }
  }

  @override
  Future<void> play() => _controller?.play() ?? Future<void>.value();

  @override
  Future<void> pause() => _controller?.pause() ?? Future<void>.value();

  @override
  Future<void> setVolume(double volume) =>
      _controller?.setVolume(volume) ?? Future<void>.value();

  @override
  void setMixWithOthers(bool mix) {
    // video_player only accepts mixWithOthers as a creation option
    // (VideoPlayerOptions), not at runtime — the Tizen fallback keeps the
    // platform default. BetterPlayer (the normal path) handles it above.
  }

  @override
  Future<void> seekBy(Duration delta) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await seekTo(controller.value.position + delta);
  }

  @override
  Future<void> seekTo(Duration targetPosition) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.seekTo(
      Duration(milliseconds: targetPosition.inMilliseconds.clamp(0, 1 << 31)),
    );
  }

  @override
  bool get isInitialized => _controller?.value.isInitialized ?? false;

  @override
  bool get isPlaying => _controller?.value.isPlaying ?? false;

  @override
  Duration get position => _controller?.value.position ?? Duration.zero;

  @override
  Duration? get duration => _controller?.value.duration;

  @override
  double get aspectRatio => _controller?.value.aspectRatio ?? 16 / 9;

  @override
  String? get errorDescription => _controller?.value.errorDescription;

  @override
  Widget buildView() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox();
    }
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: aspectRatio * 1000,
        height: 1000,
        child: VideoPlayer(controller),
      ),
    );
  }

  void _teardown() {
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onChange);
      controller.dispose();
    }
    _controller = null;
  }

  @override
  void dispose() {
    _teardown();
    // open() reuses this stream, so only the final dispose may close it.
    if (!_events.isClosed) _events.close();
  }
}

/// Selects the backend. Kept injectable so tests can force either one.
abstract class PlaybackBackendFactory {
  const PlaybackBackendFactory();

  PlaybackBackend create();
}

class DefaultPlaybackBackendFactory extends PlaybackBackendFactory {
  const DefaultPlaybackBackendFactory({
    this.preferBetter = true,
    this.forceBetter,
    this.forceVideo,
  });

  /// The persisted Settings rollout flag. Tizen always overrides it.
  final bool preferBetter;
  final bool? forceBetter;
  final bool? forceVideo;

  static bool isTizen() =>
      !kIsWeb &&
      (Platform.operatingSystem.toLowerCase().contains('tizen') ||
          defaultTargetPlatform.name == 'tizen');

  @override
  PlaybackBackend create() {
    if (forceVideo == true || isTizen()) return VideoPlaybackBackend();
    if (forceBetter == true || preferBetter) {
      return BetterPlaybackBackend();
    }
    return VideoPlaybackBackend();
  }
}
