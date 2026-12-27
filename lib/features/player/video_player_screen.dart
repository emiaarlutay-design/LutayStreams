import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/di/providers.dart';
import '../../core/network/dami_tv_proxy.dart';
import '../../core/router/app_router.dart';
import '../../core/utils/player_diagnostics.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../data/models/highlight.dart';
import '../../data/models/stream_source.dart';
import '../../data/repositories/highlights_repository.dart';
import '../../domain/providers.dart';
import '../../domain/services/resolvers/stream_resolution_service.dart';
import 'backends/playback_backend.dart';
import 'source_picker_sheet.dart';

class VideoPlayerScreen extends ConsumerStatefulWidget {
  const VideoPlayerScreen({required this.args, super.key});

  final PlayerRouteArgs args;

  @override
  ConsumerState<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends ConsumerState<VideoPlayerScreen> {
  late List<StreamSource> _streams;
  int _index = 0;
  PlaybackBackend? _backend;
  StreamSubscription<PlaybackEvent>? _backendEvents;
  bool _initializing = true;
  bool _controlsVisible = true;
  bool _switching = false;
  bool _hasPlayed = false;
  bool _muted = false;
  double _volume = 1;
  final FocusNode _focusNode = FocusNode();
  // Explicit nodes for every on-screen button so the remote can reach
  // them: the surface handler otherwise swallows all arrow keys for
  // seek/volume and CENTER always toggles play, leaving the buttons
  // clickable-only (mouse) and dead on a TV remote.
  final FocusNode _topBackNode = FocusNode(debugLabel: 'player-back');
  final FocusNode _topCastNode = FocusNode(debugLabel: 'player-cast');
  final FocusNode _topMuteNode = FocusNode(debugLabel: 'player-mute');
  final FocusNode _topSourceNode = FocusNode(debugLabel: 'player-source');
  final FocusNode _bottomBack10Node = FocusNode(debugLabel: 'player-back10');
  final FocusNode _bottomPlayNode = FocusNode(debugLabel: 'player-play');
  final FocusNode _bottomFwd10Node = FocusNode(debugLabel: 'player-fwd10');
  final Map<int, FocusNode> _chipNodes = <int, FocusNode>{};
  final Map<int, BuildContext> _chipContexts = <int, BuildContext>{};
  final ScrollController _chipsScroll = ScrollController();

  void _ensureChipVisible(int index) {
    final chipContext = _chipContexts[index];
    if (chipContext == null || !chipContext.mounted) return;
    Scrollable.ensureVisible(
      chipContext,
      alignment: 0.5,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
  }

  FocusNode _chipNode(int index) => _chipNodes.putIfAbsent(
    index,
    () => FocusNode(debugLabel: 'player-chip-$index'),
  );
  String? _error;
  Timer? _tickTimer;
  int _lastTickSecond = -1;

  bool _wakeLockHeld = false;

  /// Drives only the seekbar/time texts on each new playback second, so
  /// the 500ms poll doesn't rebuild the whole player screen (top bar,
  /// chip list, video view) every second.
  final ValueNotifier<int> _positionSecond = ValueNotifier<int>(-1);
  Widget? _cachedView;

  @override
  void initState() {
    super.initState();
    // Matches open directly in fullscreen landscape — no toggle needed.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    final resolver = ref.read(streamResolverProvider);
    _streams = widget.args.streams
        .where(
          (stream) =>
              stream.isSupportedOnDevice &&
              (!stream.requiresDrm || stream.hasClearKey) &&
              !resolver.isSuppressed(stream),
        )
        .toList();
    _index = _streams.isEmpty
        ? 0
        : widget.args.initialIndex.clamp(0, _streams.length - 1);
    // Neither backend emits periodic progress events, so poll the position
    // twice a second and rebuild only when the displayed second changes.
    // Without this the seek bar/time stay frozen at 0:00 during VOD playback
    // even though the engine is playing and knows the duration.
    _tickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final backend = _backend;
      if (!mounted || backend == null || !backend.isInitialized) return;
      final second = backend.position.inSeconds;
      // Keep the TV awake while actually playing (and let it sleep when
      // paused/errored/idle on the source list): the platform only sees
      // input idleness, not "video is playing", so without this the
      // screensaver fires mid-match on Fire TV / Google TV.
      final wantLock = backend.isPlaying && !_initializing && _error == null;
      if (wantLock != _wakeLockHeld) {
        _wakeLockHeld = wantLock;
        if (wantLock) {
          WakelockPlus.enable().ignore();
        } else {
          WakelockPlus.disable().ignore();
        }
      }
      if (second != _lastTickSecond) {
        _lastTickSecond = second;
        _positionSecond.value = second;
      }
    });
    if (_streams.isNotEmpty) _open(_index);
    _revealControls();
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _controlsIdleTimer?.cancel();
    // Release the screen wake lock held while playing.
    WakelockPlus.disable().ignore();
    _positionSecond.dispose();
    _focusNode.dispose();
    _topBackNode.dispose();
    _topCastNode.dispose();
    _topMuteNode.dispose();
    _topSourceNode.dispose();
    _bottomBack10Node.dispose();
    _bottomPlayNode.dispose();
    _bottomFwd10Node.dispose();
    for (final node in _chipNodes.values) {
      node.dispose();
    }
    _chipNodes.clear();
    _chipContexts.clear();
    _chipsScroll.dispose();
    _disposeBackend();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _disposeBackend() {
    _backendEvents?.cancel();
    _backendEvents = null;
    _backend?.dispose();
    _backend = null;
    _cachedView = null;
  }

  /// Highlight stream ids are `highlight:<itemId>:<provider>`; recover the
  /// item id the repository uses for the resolved stream's id/name.
  static String _highlightItemId(StreamSource source) {
    var id = source.id;
    const prefix = 'highlight:';
    if (id.startsWith(prefix)) id = id.substring(prefix.length);
    final provider = source.channelName;
    if (provider != null && id.endsWith(':$provider')) {
      id = id.substring(0, id.length - provider.length - 1);
    }
    return id;
  }

  int _openSeq = 0;
  int _recoveryAttempts = 0;

  Future<void> _open(int index) async {
    if (_streams.isEmpty) return;
    final seq = ++_openSeq;
    _disposeBackend();
    _switching = true;
    _hasPlayed = false;
    _lastTickSecond = -1;
    _recoveryAttempts = 0;
    setState(() {
      _index = index;
      _initializing = true;
      _error = null;
    });

    var source = _streams[index];
    // Give embeds (or blank URLs) that failed the upfront batch resolution
    // one fresh attempt at play time. Direct feeds (including TV channels)
    // skip this entirely.
    final needsFreshUrl =
        source.isEmbed ||
        source.url.trim().isEmpty ||
        StreamResolutionService.refreshableProviderIds.contains(
          source.providerId,
        );
    String? highlightError;
    if (needsFreshUrl) {
      final resolutionStarted = DateTime.now();
      try {
        if (source.providerId == 'highlight') {
          // Highlights resolve through their own repository (sealed-token
          // WebView resolution for Hoofoot, embed extraction for TSTV),
          // exactly when the source is opened/switched in the player.
          final repo = ref.read(highlightsRepositoryProvider);
          final provider = HighlightProvider.values.firstWhere(
            (p) => p.name == source.channelName,
            orElse: () => HighlightProvider.timesoccertv,
          );
          final hlSource = HighlightSource(
            provider: provider,
            sourceUrl: source.embedUrl ?? source.url,
            detailUrl: source.embedUrl ?? source.url,
            thumbnail: source.logo,
          );
          final resolved = await repo
              .resolveHighlightSource(
                hlSource,
                itemId: _highlightItemId(source),
                title: widget.args.event.title,
              )
              .timeout(const Duration(seconds: 35));
          if (resolved != null) {
            source = resolved;
          } else {
            highlightError = repo.lastResolveError;
          }
        } else {
          source = await ref
              .read(streamResolverProvider)
              .resolveAtPlay(widget.args.event, source)
              .timeout(
                Duration(
                  seconds: switch (source.providerId) {
                    'ak47' ||
                    'cricify' ||
                    'livxow' ||
                    'playfy' ||
                    'playztv' ||
                    'sktech' ||
                    'sportzx2' ||
                    'crexify' ||
                    'geesports' ||
                    'cricz74' => 22,
                    _ => 12,
                  },
                ),
              );
        }
      } catch (error, stackTrace) {
        PlayerDiagnostics.record(
          provider: source.providerId,
          name: source.name,
          url: source.url,
          headers: source.headers,
          error: 'resolve-at-play failed for ${source.url}: $error',
          eventId: widget.args.event.id,
          sourceId: source.id,
          stage: 'resolve-at-play',
          elapsedMs: DateTime.now()
              .difference(resolutionStarted)
              .inMilliseconds,
          stackTrace: stackTrace,
        );
      }
      if (seq != _openSeq) return;
      if (!identical(source, _streams[index]) && source.url.isNotEmpty) {
        // Keep the picker/chips in sync with what actually plays.
        _streams[index] = source;
      }
      if (source.isEmbed) {
        // An unresolved HTML embed page is not media — handing it to
        // video_player just produces a confusing error and an instant skip.
        final detail =
            highlightError ?? ref.read(streamResolverProvider).lastError;
        PlayerDiagnostics.record(
          provider: source.providerId,
          name: source.name,
          url: source.url,
          headers: source.headers,
          error: detail == null
              ? 'Unresolved embed page — not a playable media URL'
              : 'Unresolved embed page: $detail',
          eventId: widget.args.event.id,
          sourceId: source.id,
          stage: 'resolve-at-play',
          elapsedMs: DateTime.now()
              .difference(resolutionStarted)
              .inMilliseconds,
        );
        _switching = false;
        if (mounted && seq == _openSeq) {
          setState(() {
            _initializing = false;
            _error = 'This source could not be resolved. Trying next source…';
          });
        }
        final suppression = _suppressDeadSource(source, detail ?? '');
        // Without this the player stops on the first unresolved embed instead
        // of moving on to the next playable source.
        if (seq == _openSeq) _continueAfterFailure(suppression);
        return;
      }
    }

    // DamiTV serves signed playlists whose key/segment hops are authorised
    // differently. Route it through the local relay so ExoPlayer sees one
    // stable localhost URL with no token to expire, just like AK47's plain
    // feeds. The relay owns headers, cookies, redirects and token refresh.
    // DailyVid (Hoofoot highlights) also goes through the relay: it serves
    // EXT-X-VERSION:6 VOD playlists that some TV HLS parsers mishandle
    // (distorted colours, missing audio) while the same stream plays fine
    // elsewhere. The relay rewrites the manifest to v4 with local segment
    // routes; segment bytes are passed through untouched.
    final needsRelay =
        source.url.contains('chatgpt.hereisman.net') ||
        source.url.contains('dailyvid.click');
    if (needsRelay &&
        source.url.startsWith('http') &&
        !source.url.contains('127.0.0.1')) {
      try {
        final wrapped = await DamiTvProxy.instance.wrap(
          source.url,
          headers: source.headers,
        );
        source = source.copyWith(url: wrapped);
        if (seq == _openSeq) _streams[index] = source;
      } catch (error, stackTrace) {
        PlayerDiagnostics.record(
          provider: source.providerId,
          name: source.name,
          url: source.url,
          headers: source.headers,
          error: 'Local relay setup failed: $error',
          eventId: widget.args.event.id,
          sourceId: source.id,
          stage: 'relay-setup',
          stackTrace: stackTrace,
        );
      }
    }
    if (seq != _openSeq) return;

    // ExoPlayer reports "Source error" for everything from a 403 to an HTML
    // page. Probe the playlist first: follow redirects, repair a stale
    // Referer/Origin, retry a warming CDN, and pick a variant that responds.
    var preflightOk = false;
    var preflightDetail = '';
    StackTrace? preflightStackTrace;
    final preflightStarted = DateTime.now();
    if (source.url.startsWith('http')) {
      try {
        final result = await ref
            .read(streamPreflightProvider)
            .inspect(source)
            .timeout(const Duration(seconds: 20));
        preflightDetail = result.detail;
        preflightOk = result.ok;
        if (result.ok) {
          source = source.copyWith(url: result.url, headers: result.headers);
        }
        // A failed preflight is NOT logged here: the player still tries its
        // header attempts below and often succeeds (e.g. the source headers
        // were merely slow). It is recorded only if attempts are skipped
        // (definitive/502) or also fail (embedded in those entries).
        if (seq == _openSeq) _streams[index] = source;
      } catch (error, stackTrace) {
        preflightDetail = 'Playlist preflight error: $error';
        preflightStackTrace = stackTrace;
      }
    }
    if (seq != _openSeq) return;

    // Unkeyed DRM (Widevine-only) cannot be played; ClearKey DASH goes to
    // the Better Player backend below with a ClearKey session configured.
    if (source.requiresDrm && !source.hasClearKey) {
      _switching = false;
      if (mounted) {
        setState(() {
          _initializing = false;
          _error = 'Encrypted streams are not supported in this build.';
        });
      }
      return;
    }

    // Headers that worked for the resolver are not always accepted by the
    // video stack (e.g. a stale Referer causes a 403 on HLS segments). Try
    // the source headers, then a plain browser UA, then no headers at all.
    final definitivePreflight =
        !preflightOk &&
        StreamResolutionService.isDefinitiveFailure(preflightDetail);
    // Every preflight candidate answered 502/503: the upstream origin itself
    // is down (e.g. the relay reports "Upstream service temporarily
    // unavailable"). Retrying the player with other header sets cannot fix
    // that and costs ~6s per attempt, so skip straight to the next source.
    // This is not suppression — a later visit may succeed when it recovers.
    final serverErrorPreflight =
        !preflightOk &&
        preflightDetail.contains('HTTP 502') &&
        !preflightDetail.contains('HTTP 200') &&
        !preflightDetail.contains('HTTP 206');
    final skipAttempts = definitivePreflight || serverErrorPreflight;
    final attempts = skipAttempts
        ? <Map<String, String>>[]
        : <Map<String, String>>[
            source.headers,
            <String, String>{'User-Agent': StreamHeaderParser.browserUa},
            const <String, String>{},
          ];
    final seen = <String>{};
    Object? lastError = skipAttempts
        ? 'Playlist preflight failed:\n$preflightDetail'
        : null;

    for (final headers in attempts) {
      if (!seen.add(headers.toString())) continue;
      _disposeBackend();
      // Always Better Player (the factory still falls back to video_player
      // on Tizen, where Better Player is unavailable).
      final backend = const DefaultPlaybackBackendFactory().create();
      _backend = backend;
      _backendEvents = backend.events.listen(
        (event) => _onBackendEvent(event, seq),
      );

      final started = DateTime.now();
      try {
        await backend.open(
          source.url,
          headers: headers,
          clearKeyJson: source.hasClearKey
              ? clearKeyJsonFromLicense(source.drmLicense)
              : null,
        );
        if (seq != _openSeq) return;
        await backend.setVolume(_muted ? 0 : _volume);
        await backend.play();
        _hasPlayed = true;
        _switching = false;
        if (mounted && seq == _openSeq && backend.isInitialized) {
          setState(() => _initializing = false);
        }
        return;
      } catch (error, stackTrace) {
        // The user already switched away mid-open; the dropped backend's
        // "playback backend replaced" error is switch noise, not a failure
        // of this source. Don't record it (or keep retrying its headers).
        if (seq != _openSeq) return;
        lastError = error;
        final label = identical(headers, source.headers)
            ? 'source headers'
            : headers.isEmpty
            ? 'no headers'
            : 'browser-UA';
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        PlayerDiagnostics.record(
          provider: source.providerId,
          name: source.name,
          url: source.url,
          headers: headers,
          error: _withRelayDetail(
            '$error\nAttempt: $label (${elapsed}ms)'
            '${preflightDetail.isEmpty ? '' : '\nPreflight:\n$preflightDetail'}',
            source.url,
          ),
          eventId: widget.args.event.id,
          sourceId: source.id,
          stage: 'backend-open',
          attempt: label,
          backend: backend.runtimeType.toString(),
          elapsedMs: elapsed,
          stackTrace: stackTrace,
        );
        _disposeBackend();
      }
    }

    if (seq != _openSeq) return;
    _switching = false;
    if (skipAttempts && !preflightOk && preflightDetail.isNotEmpty) {
      PlayerDiagnostics.record(
        provider: source.providerId,
        name: source.name,
        url: source.url,
        headers: source.headers,
        error: _withRelayDetail(
          'Playlist preflight failed:\n$preflightDetail',
          source.url,
        ),
        eventId: widget.args.event.id,
        sourceId: source.id,
        stage: 'playlist-preflight',
        elapsedMs: DateTime.now().difference(preflightStarted).inMilliseconds,
        stackTrace: preflightStackTrace,
      );
    }
    final suppression = _suppressDeadSource(
      source,
      '${lastError ?? ''}\n$preflightDetail',
    );
    if (mounted && seq == _openSeq) {
      final detail = _withRelayDetail(
        lastError?.toString() ?? 'This source could not be opened.',
        source.url,
      );
      setState(() {
        _initializing = false;
        _error = preflightDetail.isNotEmpty && !preflightOk
            ? '$detail\n\nPreflight:\n$preflightDetail'
            : detail;
      });
    }
    if (seq == _openSeq) _continueAfterFailure(suppression);
  }

  ({bool suppressed, StreamSource? next}) _suppressDeadSource(
    StreamSource source,
    Object error,
  ) {
    if (!StreamResolutionService.isDefinitiveFailure(error)) {
      return (suppressed: false, next: null);
    }
    ref.read(streamResolverProvider).suppress(source);
    final current = _streams.indexWhere(
      (candidate) =>
          candidate.providerId == source.providerId &&
          candidate.id == source.id,
    );
    // Capture the next row before removal. Opening the same numeric index
    // afterwards then selects the shifted row instead of skipping a source.
    final next = current >= 0 && current + 1 < _streams.length
        ? _streams[current + 1]
        : null;
    _streams.removeWhere(
      (candidate) =>
          candidate.providerId == source.providerId &&
          candidate.id == source.id,
    );
    if (_streams.isNotEmpty) _index = _index.clamp(0, _streams.length - 1);
    return (suppressed: true, next: next);
  }

  void _continueAfterFailure(
    ({bool suppressed, StreamSource? next}) suppression,
  ) {
    final next = suppression.next;
    if (next != null) {
      final index = _streams.indexWhere(
        (source) =>
            source.providerId == next.providerId && source.id == next.id,
      );
      if (index >= 0) {
        _open(index);
        return;
      }
    }
    if (!suppression.suppressed) _tryNextSource();
  }

  static String _withRelayDetail(Object error, String url) {
    final text = error.toString();
    // DamiTV, relayed chatgpt.hereisman.net feeds and other proxied sources all
    // end up as localhost URLs. Show the relay's upstream status for each of
    // them, not just DamiTV — otherwise relayed failures look like dead links.
    if (!url.contains('127.0.0.1')) return text;
    final proxy = DamiTvProxy.instance;
    final relay = proxy.lastError;
    final request = proxy.lastRequest;
    final buffer = StringBuffer(text);
    if (request != null) buffer.write('\nRelay request: $request');
    final segment = proxy.lastSegment;
    if (segment != null) buffer.write('\nRelay segment: $segment');
    final timing = proxy.lastTiming;
    if (timing != null) buffer.write('\nRelay timing: $timing');
    final finalUrl = proxy.lastFinalUrl;
    if (finalUrl != null) buffer.write('\nRelay final URL: $finalUrl');
    final contentType = proxy.lastContentType;
    if (contentType != null) buffer.write('\nRelay content-type: $contentType');
    if (relay != null) buffer.write('\nRelay: $relay');
    return buffer.toString();
  }

  void _onBackendEvent(PlaybackEvent event, int seq) {
    if (seq != _openSeq) return;
    if (event.kind == PlaybackEventKind.initialized) {
      if (mounted) setState(() => _initializing = false);
    }
    if (event.kind == PlaybackEventKind.error) {
      if (_switching || !mounted || _streams.isEmpty) return;
      final source = _streams[_index.clamp(0, _streams.length - 1)];
      PlayerDiagnostics.record(
        provider: source.providerId,
        name: source.name,
        url: source.url,
        headers: source.headers,
        error: _withRelayDetail(event.message ?? 'Playback failed', source.url),
        eventId: widget.args.event.id,
        sourceId: source.id,
        stage: 'playback-event',
        backend: _backend?.runtimeType.toString(),
      );
      final suppression = _suppressDeadSource(
        source,
        _withRelayDetail(event.message ?? '', source.url),
      );
      if (!suppression.suppressed && _hasPlayed && _recoveryAttempts < 2) {
        // HLS segment tokens can expire mid-playback. Reopen the same source
        // with a freshly resolved URL before giving up.
        final attempt = _recoveryAttempts + 1;
        _open(_index);
        _recoveryAttempts = attempt;
        return;
      }
      setState(() {
        _initializing = false;
        _error = PlayerDiagnostics.failures.first.full;
      });
      // A stream that never started can safely fall through to the next one.
      // A definitively dead stream advances to the row captured before its
      // removal, even if it had previously played.
      if (suppression.suppressed) {
        _continueAfterFailure(suppression);
      } else if (!_hasPlayed) {
        _tryNextSource();
      }
      return;
    }
    // Buffering/finished events change nothing visible here (the tick
    // poll drives position); rebuilding the whole screen for them was
    // pure overhead on TV SoCs.
  }

  void _tryNextSource() {
    if (_switching) return;
    if (_index < _streams.length - 1) {
      _open(_index + 1);
    }
  }

  Future<void> _nextSourceManually() async {
    if (_index < _streams.length - 1) await _open(_index + 1);
  }

  void _toggleMute() {
    _revealControls();
    _muted = !_muted;
    _backend?.setVolume(_muted ? 0 : _volume);
    setState(() {});
  }

  void _adjustVolume(double delta) {
    _volume = (_volume + delta).clamp(0.0, 1.0);
    _muted = _volume == 0;
    _backend?.setVolume(_volume);
    setState(() {});
  }

  /// Channel-style zap between sources (wraps around the list).
  void _zapSource(int index) {
    if (_streams.isEmpty) return;
    final target = index % _streams.length;
    final normalized = target < 0 ? target + _streams.length : target;
    if (normalized == _index) return;
    _open(normalized);
  }

  Future<void> _showShortcutsHelp() async {
    // Don't let the chrome vanish under the modal.
    _controlsIdleTimer?.cancel();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Shortcuts'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Space / Enter — Play / pause, or use the focused button'),
            Text('← → — Seek ∓10s'),
            Text('↑ ↓ — Jump between the video and the controls row'),
            Text('Vol + / Vol − — Volume'),
            Text('CH+ / CH− — Next / previous source'),
            Text('1–9 — Jump to source'),
            Text('M — Mute / unmute'),
            Text('Back — Exit to stream selection'),
            Text('No input for 3s — Controls hide automatically'),
            Text('? — This help'),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _focusNode.requestFocus();
    _revealControls();
  }

  void _seek(Duration delta) {
    _revealControls();
    _backend?.seekBy(delta);
  }

  void _togglePlay() {
    _revealControls();
    final backend = _backend;
    if (backend == null || !backend.isInitialized) return;
    if (backend.isPlaying) {
      backend.pause();
    } else {
      backend.play();
    }
    setState(() {});
  }

  Timer? _controlsIdleTimer;

  /// Shows the controls and (re)arms the 3s auto-hide: after 3 seconds
  /// with no key/tap activity the chrome fades away on its own. Any
  /// interaction pokes this again.
  void _revealControls() {
    if (!mounted) return;
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _controlsIdleTimer?.cancel();
    _controlsIdleTimer = Timer(const Duration(seconds: 3), _autoHideControls);
  }

  void _autoHideControls() {
    if (!mounted || !_controlsVisible || _initializing) return;
    setState(() => _controlsVisible = false);
    _focusNode.requestFocus();
  }

  /// Any tap on the player surface (video, loading throbber, or empty space
  /// around it) must reveal the chrome so the user can switch source or exit.
  /// Because the video is a native texture/platform view (UiKitView on iOS),
  /// a GestureDetector with the default deferToChild behaviour only sees taps
  /// that hit a Flutter child — everything else was swallowed. An opaque
  /// full-screen hit layer above the video catches all of them.
  void _handleSurfaceTap() {
    final backend = _backend;
    final loading =
        _initializing || (backend != null && !backend.isInitialized);
    if (loading) {
      // Keep the chrome reachable while a source is loading/buffering.
      _revealControls();
      return;
    }
    if (_controlsVisible) {
      _controlsIdleTimer?.cancel();
      setState(() => _controlsVisible = false);
      _focusNode.requestFocus();
    } else {
      _revealControls();
    }
  }

  /// BACK leaves the player immediately (back to stream selection).
  /// Android delivers one physical BACK press twice — as a goBack key
  /// event and as a system pop request routed through the PopScope
  /// below — so the key handler must NOT also act on goBack, or the
  /// press would pop twice (player + detail screen). System back
  /// therefore flows only through [_handleSystemBack]; the key handler
  /// keeps just Escape, and taps on the on-screen arrow call
  /// [_handleBack] once. Auto-hide is the only way the chrome leaves
  /// without exiting.
  void _handleBack() {
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _handleSystemBack() {
    if (!mounted) return;
    // Pop directly: this callback runs inside the framework's own
    // maybePop for this route, so popping here removes exactly this
    // route and the outer request completes without popping further.
    Navigator.of(context).pop();
  }

  /// Deterministic D-pad movement between control rows: top bar ↔ source
  /// chips ↔ bottom row ↔ video surface. Geometric focus traversal
  /// (focusInDirection) proved unreliable on real TVs — band/distance
  /// heuristics at TV resolutions could land nowhere, leaving the user
  /// pressing arrows with no visible effect and no way to reach the
  /// source gear or chips. Rows/columns here are explicit.
  void _moveControlFocus(FocusNode node, LogicalKeyboardKey key) {
    final top = <FocusNode>[
      _topBackNode,
      _topCastNode,
      _topMuteNode,
      _topSourceNode,
    ];
    final bottom = <FocusNode>[
      if (_backend != null) _bottomBack10Node,
      _bottomPlayNode,
      if (_backend != null) _bottomFwd10Node,
    ];
    // Primary focus is often an internal descendant node of a button
    // (InkWell creates its own), not the node we passed in — identity
    // checks against our nodes then miss and movement silently dies.
    // Resolve up to the known control node via ancestors.
    final known = <FocusNode>{...top, ...bottom, ..._chipNodes.values};
    for (final candidate in <FocusNode>[node, ...node.ancestors]) {
      if (known.contains(candidate)) {
        node = candidate;
        break;
      }
    }
    final hasChips = _streams.length >= 2;
    final chipIndex = _chipNodes.entries
        .where((entry) => entry.value == node)
        .map((entry) => entry.key)
        .firstOrNull;

    final int row;
    final int col;
    if (top.contains(node)) {
      row = 0;
      col = top.indexOf(node);
    } else if (chipIndex != null) {
      row = 1;
      col = chipIndex;
    } else if (bottom.contains(node)) {
      row = 2;
      col = bottom.indexOf(node);
    } else {
      // Error-placeholder buttons etc.: fall back to geometric traversal.
      final direction = switch (key) {
        LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
        LogicalKeyboardKey.arrowRight => TraversalDirection.right,
        LogicalKeyboardKey.arrowUp => TraversalDirection.up,
        LogicalKeyboardKey.arrowDown => TraversalDirection.down,
        _ => null,
      };
      if (direction != null) node.focusInDirection(direction);
      return;
    }

    void focusTop(int index) =>
        top[index.clamp(0, top.length - 1)].requestFocus();
    void focusChip(int index) {
      final clamped = index.clamp(0, _streams.length - 1);
      _ensureChipVisible(clamped);
      _chipNode(clamped).requestFocus();
    }

    void focusBottom(int index) =>
        bottom[index.clamp(0, bottom.length - 1)].requestFocus();

    switch (key) {
      case LogicalKeyboardKey.arrowLeft:
        if (row == 0) {
          focusTop(col - 1);
        } else if (row == 1) {
          focusChip(col - 1);
        } else {
          focusBottom(col - 1);
        }
      case LogicalKeyboardKey.arrowRight:
        if (row == 0) {
          focusTop(col + 1);
        } else if (row == 1) {
          focusChip(col + 1);
        } else {
          focusBottom(col + 1);
        }
      case LogicalKeyboardKey.arrowUp:
        if (row == 2) {
          // Bottom row up → chips (current source), else the gear button.
          if (hasChips) {
            focusChip(_index);
          } else {
            focusTop(top.length - 1);
          }
        } else if (row == 1) {
          focusTop(top.length - 1);
        }
      case LogicalKeyboardKey.arrowDown:
        if (row == 0) {
          if (hasChips) focusChip(_index);
        } else if (row == 1) {
          focusBottom(bottom.indexOf(_bottomPlayNode));
        } else {
          _focusNode.requestFocus();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = _backend;
    final initialized = backend?.isInitialized ?? false;
    final source = _streams.isEmpty
        ? null
        : _streams[_index.clamp(0, _streams.length - 1)];

    // The platform back key (Android TV remotes) never reaches the Focus
    // handler below — it arrives as a route-pop request. Intercept it so
    // the first back hides the controls (fullscreen) via _handleBack and
    // only the second back actually leaves the player.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleSystemBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            // Digit keys zap straight to a source (CH-style quick jump).
            final digit = int.tryParse(
              event.logicalKey.keyLabel.isNotEmpty
                  ? event.logicalKey.keyLabel
                  : '',
            );
            if (digit != null && digit >= 1 && digit <= 9) {
              _zapSource(digit - 1);
              return KeyEventResult.handled;
            }
            // Any remote activity keeps the chrome alive another 3s.
            // (Escape exits immediately via _handleBack below.)
            if (event.logicalKey != LogicalKeyboardKey.escape) {
              _revealControls();
            }
            // D-pad routing between the video surface and the controls.
            // While a button/chip has focus, arrows move focus (DOWN from
            // the bottom row returns to the surface) and Centre activates
            // the button instead of toggling play. On the bare surface,
            // arrows keep their seek/volume meanings below.
            final primary = FocusManager.instance.primaryFocus;
            final controlFocused =
                primary != null &&
                primary != _focusNode &&
                _focusNode.descendants.contains(primary);
            final direction = switch (event.logicalKey) {
              LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
              LogicalKeyboardKey.arrowRight => TraversalDirection.right,
              LogicalKeyboardKey.arrowUp => TraversalDirection.up,
              LogicalKeyboardKey.arrowDown => TraversalDirection.down,
              _ => null,
            };
            if (controlFocused && direction != null) {
              _moveControlFocus(primary, event.logicalKey);
              return KeyEventResult.handled;
            }
            if (controlFocused &&
                (event.logicalKey == LogicalKeyboardKey.enter ||
                    event.logicalKey == LogicalKeyboardKey.select ||
                    event.logicalKey == LogicalKeyboardKey.space)) {
              // Let the focused button activate itself.
              return KeyEventResult.ignored;
            }
            switch (event.logicalKey) {
              // No goBack case: Android TV remotes deliver BACK as a system
              // pop request (handled by the PopScope) as well as a key
              // event; acting on both pops an extra route. Escape (keyboard/
              // Tizen remotes) only ever arrives as a key event.
              case LogicalKeyboardKey.escape:
                _handleBack();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.mediaPlayPause:
              case LogicalKeyboardKey.space:
              case LogicalKeyboardKey.enter:
              case LogicalKeyboardKey.select:
                _togglePlay();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.mediaStop:
                _backend?.pause();
                setState(() {});
                return KeyEventResult.handled;
              case LogicalKeyboardKey.mediaFastForward:
              case LogicalKeyboardKey.arrowRight:
                _revealControls();
                _seek(const Duration(seconds: 10));
                return KeyEventResult.handled;
              case LogicalKeyboardKey.mediaRewind:
              case LogicalKeyboardKey.arrowLeft:
                _revealControls();
                _seek(const Duration(seconds: -10));
                return KeyEventResult.handled;
              case LogicalKeyboardKey.channelUp:
                _zapSource(_index + 1);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.channelDown:
                _zapSource(_index - 1);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.audioVolumeUp:
                _revealControls();
                _adjustVolume(0.1);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowUp:
                if (_controlsVisible) {
                  // Surface + Up enters the control row (play/pause first).
                  _bottomPlayNode.requestFocus();
                } else {
                  _revealControls();
                  _adjustVolume(0.1);
                }
                return KeyEventResult.handled;
              case LogicalKeyboardKey.audioVolumeDown:
                _revealControls();
                _adjustVolume(-0.1);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowDown:
                if (_controlsVisible) {
                  _bottomPlayNode.requestFocus();
                } else {
                  _revealControls();
                  _adjustVolume(-0.1);
                }
                return KeyEventResult.handled;
              case LogicalKeyboardKey.keyM:
                _revealControls();
                _toggleMute();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.question:
              case LogicalKeyboardKey.f1:
                _showShortcutsHelp();
                return KeyEventResult.handled;
              default:
                return KeyEventResult.ignored;
            }
          },
          child: Listener(
            // A drag/swipe on the video surface counts as activity too, so
            // the controls come back on mobile instead of them staying hidden.
            onPointerMove: (_) {
              if (!_controlsVisible) _revealControls();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _handleSurfaceTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Fill the entire screen: no letterboxing, no black side bars.
                  if (initialized)
                    _cachedView ??= backend!.buildView()
                  else if (_initializing)
                    const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    )
                  else
                    const SizedBox.shrink(),
                  // Sits above the native view and spinner, below the controls
                  // and error buttons, so taps anywhere on the surface register.
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _handleSurfaceTap,
                    ),
                  ),
                  if (_error != null && !_initializing)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(
                          alpha: initialized ? 0.88 : 1.0,
                        ),
                        child: _ErrorPlaceholder(
                          message: _error!,
                          onRetry: () => _open(_index),
                          onNext: _index < _streams.length - 1
                              ? _nextSourceManually
                              : null,
                        ),
                      ),
                    ),
                  if (_controlsVisible) ...[
                    _topBar(source),
                    _sourceChips(),
                    _bottomControls(backend),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(StreamSource? source) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Colors.black87, Colors.transparent],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 26),
        child: Row(
          children: [
            IconButton(
              focusNode: _topBackNode,
              tooltip: 'Back',
              focusColor: Colors.white38,
              color: Colors.white,
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: _handleBack,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.args.event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (source != null)
                    Text(
                      '${source.quality.label} · ${source.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              focusNode: _topCastNode,
              tooltip: 'Cast',
              focusColor: Colors.white38,
              color: Colors.white,
              icon: const Icon(Icons.cast_outlined),
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Casting is not available in this build.'),
                ),
              ),
            ),
            IconButton(
              focusNode: _topMuteNode,
              tooltip: 'Mute / unmute',
              focusColor: Colors.white38,
              color: Colors.white,
              icon: Icon(
                _muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              ),
              onPressed: _toggleMute,
            ),
            IconButton(
              focusNode: _topSourceNode,
              tooltip: 'Change source',
              focusColor: Colors.white38,
              color: Colors.white,
              icon: const Icon(Icons.settings_outlined),
              onPressed: _pickSource,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sourceChips() {
    if (_streams.length < 2) return const SizedBox.shrink();
    return Positioned(
      top: 84,
      left: 0,
      right: 0,
      child: SizedBox(
        height: 34,
        // Eager Row in a SingleChildScrollView (not ListView.builder):
        // every chip is built and attached, so requestFocus() always
        // lands — with the lazy list, off-screen chips had no widget and
        // focus silently died at the cache edge. Source counts are tens,
        // so building all chips up front is cheap.
        // Scrolling through stream chips is active input: re-arm the 3s
        // auto-hide so the controls don't vanish mid-swipe on mobile.
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification ||
                notification is ScrollUpdateNotification) {
              _revealControls();
            }
            return false;
          },
          child: SingleChildScrollView(
            controller: _chipsScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (var index = 0; index < _streams.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  Builder(
                    builder: (context) {
                      _chipContexts[index] = context;
                      final item = _streams[index];
                      final selected = index == _index;
                      final node = _chipNode(index);
                      return ListenableBuilder(
                        listenable: node,
                        builder: (context, _) {
                          final focused = node.hasFocus;
                          return InkWell(
                            focusNode: node,
                            focusColor: Colors.white38,
                            onTap: () => _open(index),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(10),
                                border: focused
                                    ? Border.all(color: Colors.white, width: 3)
                                    : selected
                                    ? Border.all(
                                        color: Colors.white,
                                        width: 1.4,
                                      )
                                    : null,
                              ),
                              child: Text(
                                item.name,
                                style: TextStyle(
                                  color: Colors.white.withValues(
                                    alpha: selected ? 1 : 0.75,
                                  ),
                                  fontSize: 11,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomControls(PlaybackBackend? backend) {
    final playing = backend?.isPlaying ?? false;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: <Color>[Colors.black87, Colors.transparent],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(16, 34, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: _positionSecond,
              builder: (context, _, _) {
                final position = backend?.position ?? Duration.zero;
                final duration = backend?.duration ?? Duration.zero;
                final progress = duration.inMilliseconds == 0
                    ? 0.0
                    : (position.inMilliseconds / duration.inMilliseconds).clamp(
                        0.0,
                        1.0,
                      );
                return Row(
                  children: [
                    Text(
                      _format(position),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          void seekAt(double dx) {
                            final dur = backend?.duration;
                            if (dur == null ||
                                dur.inMilliseconds == 0 ||
                                constraints.maxWidth <= 0) {
                              return;
                            }
                            final fraction = (dx / constraints.maxWidth).clamp(
                              0.0,
                              1.0,
                            );
                            _backend?.seekTo(
                              Duration(
                                milliseconds: (dur.inMilliseconds * fraction)
                                    .round(),
                              ),
                            );
                            _lastTickSecond = -1;
                            setState(() {});
                          }

                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (details) =>
                                seekAt(details.localPosition.dx),
                            onHorizontalDragUpdate: (details) =>
                                seekAt(details.localPosition.dx),
                            child: SizedBox(
                              height: 20,
                              child: Center(
                                child: LinearProgressIndicator(
                                  value: progress,
                                  color: Colors.white,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _format(duration),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (backend != null)
                  IconButton(
                    focusNode: _bottomBack10Node,
                    tooltip: 'Back 10s',
                    focusColor: Colors.white38,
                    color: Colors.white,
                    icon: const Icon(Icons.replay_10_outlined),
                    onPressed: () => _seek(const Duration(seconds: -10)),
                  ),
                ListenableBuilder(
                  listenable: _bottomPlayNode,
                  builder: (context, _) => Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      // A bold ring when remote-focused: the plain
                      // focusColor tint on the white circle was invisible
                      // at TV distance.
                      border: _bottomPlayNode.hasFocus
                          ? Border.all(color: Colors.black, width: 3)
                          : null,
                    ),
                    child: IconButton(
                      focusNode: _bottomPlayNode,
                      tooltip: playing ? 'Pause' : 'Play',
                      focusColor: Colors.black26,
                      color: Colors.black,
                      icon: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      onPressed: _togglePlay,
                    ),
                  ),
                ),
                if (backend != null)
                  IconButton(
                    focusNode: _bottomFwd10Node,
                    tooltip: 'Forward 10s',
                    focusColor: Colors.white38,
                    color: Colors.white,
                    icon: const Icon(Icons.forward_10_outlined),
                    onPressed: () => _seek(const Duration(seconds: 10)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  Future<void> _pickSource() async {
    _controlsIdleTimer?.cancel();
    final next = await showSourcePicker(
      context: context,
      streams: _streams,
      currentIndex: _index,
    );
    // Sheets/dialogs move focus into their own scope; hand it back to the
    // player surface so remote keys keep working after picking a source.
    if (!mounted) return;
    _focusNode.requestFocus();
    _revealControls();
    if (next != null) _open(next);
  }
}

class _ErrorPlaceholder extends StatelessWidget {
  const _ErrorPlaceholder({
    required this.message,
    required this.onRetry,
    this.onNext,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.play_disabled_outlined,
              size: 48,
              color: Colors.white70,
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white54),
              ),
              child: const Text('Retry'),
            ),
            if (onNext != null) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: onNext,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white54),
                ),
                child: const Text('Next source'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
