import 'package:flutter/foundation.dart';

import '../../../data/models/sport_event.dart';
import '../../../core/utils/stream_header_parser.dart';
import '../../../data/models/stream_source.dart';
import '../stream_resolver_service.dart';
import 'ak47_resolver.dart';
import 'sportify_resolver.dart';
import 'sportzx_resolver.dart';
import 'webview_embed_resolver.dart';

/// Resolves every provider-specific embed into a playable HLS source.
/// All decryption runs inside the app — the user never configures a bridge.
class StreamResolutionService {
  StreamResolutionService({
    required this.dudeTv,
    required this.sportzX,
    required this.ak47,
    required this.sportify,
    required this.webViewProbe,
  });

  final DudeTvStreamResolver dudeTv;
  final SportzXResolver sportzX;
  final Ak47Resolver ak47;
  final SportifyResolver sportify;
  final WebViewEmbedProbe webViewProbe;

  /// Why the most recent single-source resolution failed, for diagnostics.
  String? lastError;

  /// Definitively dead feeds are suppressed briefly so the player stops
  /// offering them on every source switch.
  final Map<String, DateTime> _deadUntil = <String, DateTime>{};
  static const Duration _deadCooldown = Duration(minutes: 5);

  static String _sourceKey(StreamSource source) =>
      '${source.providerId}|${source.id}';

  /// Marks a source as definitively dead (404/410 or an explicit upstream
  /// refusal) so the player removes it from the picker instead of repeatedly
  /// retrying it. The stable source ID is used because preflight and the local
  /// relay both rewrite URLs.
  void suppress(StreamSource source) {
    final until = DateTime.now().add(_deadCooldown);
    _deadUntil[_sourceKey(source)] = until;
    _deadUntil['${source.providerId}|${source.url}'] = until;
    final embedUrl = source.embedUrl;
    if (embedUrl != null && embedUrl.isNotEmpty) {
      _deadUntil['${source.providerId}|$embedUrl'] = until;
    }
  }

  bool isSuppressed(StreamSource source) {
    final key = _sourceKey(source);
    final until = _deadUntil[key];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _deadUntil.remove(key);
    return false;
  }

  /// Only responses that positively identify a dead upstream resource belong
  /// here. A 403, timeout or TLS failure may be network-specific and must not
  /// hide an otherwise healthy source.
  static bool isDefinitiveFailure(Object error) {
    final text = error.toString().toLowerCase();
    return RegExp(r'\bhttp(?:\s*status)?\s*(?:code\s*)?[:=]?\s*(?:404|410)\b')
            .hasMatch(text) ||
        RegExp(r'\bstatus(?:\s+code)?\s*[:=]?\s*(?:404|410)\b')
            .hasMatch(text) ||
        RegExp(r'\b(?:404|410)\s+(?:not found|gone)\b').hasMatch(text) ||
        RegExp(r'\binvalid status code of\s*(?:404|410)\b').hasMatch(text) ||
        text.contains('stream not available') ||
        text.contains('channel not on a live match');
  }

  static bool _isResolutionFailure(Object error) =>
      isDefinitiveFailure(error) ||
      error.toString().contains('Failed host lookup');

  static const Duration _batchTimeout = Duration(seconds: 4);

  /// Providers resolved through [SportifyResolver] whose detail files list
  /// every channel for a match (expanded in [resolve]).
  static const Set<String> _sportifyProviderIds = <String>{
    'cricify',
    'livxow',
    'playfy',
    'playztv',
    'sktech',
    'sportzx2',
    'crexify',
    'geesports',
    'aksports',
  };

  /// Providers whose playlist URLs are signed/short-lived and must be minted
  /// again at the moment the user opens the stream.
  static const Set<String> refreshableProviderIds = <String>{
    'dudetv',
    'sportzx',
  };

  Future<List<StreamSource>> resolve(
    SportEvent event, {
    Duration timeout = _batchTimeout,
  }) async {
    var streams = event.streams;
    if (event.sourceIds.contains('dudetv') && event.sourceEventId != null) {
      try {
        streams = await dudeTv.resolve(event).timeout(timeout);
      } catch (_) {}
    }
    if (event.sourceIds.contains('sportzx') && event.sourceEventId != null) {
      try {
        final sportz = await sportzX.resolve(event).timeout(timeout);
        // Only replace rows that are still blank; another provider may have
        // already filled the shared catalogue's URLs.
        streams = [
          for (var i = 0; i < streams.length; i++)
            !streams[i].hasUrl && i < sportz.length ? sportz[i] : streams[i],
        ];
      } catch (_) {}
    }

    // Resolve in parallel with a hard cap so one slow embed cannot stall the
    // entire source list. Template-family detail files carry the full
    // channel list (Willow/Fancode ClearKey DASH included), so expand those
    // placeholders into one named source per channel like the official apps
    // (SportzX (API), PlayFy, CrexiFy, GeeSports, Cricify, SKTech, …).
    // AK47 listings already create one placeholder per named link, so only
    // its single-placeholder rows expand.
    final resolved = <StreamSource>[];
    await Future.wait(
      streams.map((source) async {
        try {
          final expandable =
              _sportifyProviderIds.contains(source.providerId) ||
              (source.providerId == 'ak47' && !source.id.contains('#'));
          if (expandable) {
            final many = source.providerId == 'ak47'
                ? await ak47.resolveAll(source).timeout(timeout)
                : await sportify.resolveAll(source).timeout(timeout);
            if (many.isNotEmpty) {
              resolved.addAll(many.map((s) => _remember(source, s)));
              return;
            }
          }
          final single = await _resolveOne(source).timeout(timeout);
          resolved.add(single ?? source);
        } catch (_) {
          resolved.add(source);
        }
      }),
    );
    return resolved
        .where((source) => source.isSupportedOnDevice && !isSuppressed(source))
        .toList(growable: false);
  }

  /// True for URLs already wrapped by the local relay.
  static bool isRelayedUrl(String url) => url.contains('127.0.0.1');

  /// Resolves a single source when it is opened, so short-lived tokens and
  /// embeds that failed the upfront batch resolution get a fresh attempt.
  Future<StreamSource> resolveAtPlay(
    SportEvent event,
    StreamSource source,
  ) async {
    lastError = null;
    // A localhost URL has already been resolved and wrapped in the relay. The
    // upstream URL is hidden behind that route, so re-resolving the event can
    // only time out (12s here) and never produces a fresher link.
    if (isRelayedUrl(source.url)) return source;
    // DudeTV keeps signed channel URLs in a cache populated by the batch
    // pass. Fetch just this event's channel feed after dropping the cache,
    // falling back to the existing URL if that feed is slow.
    if (source.providerId == 'dudetv' &&
        event.sourceEventId != null &&
        event.streams.isNotEmpty) {
      try {
        dudeTv.invalidate();
        final fresh = await dudeTv
            .resolve(event)
            .timeout(const Duration(seconds: 8));
        return fresh.firstWhere(
          (item) => item.id == source.id && item.hasUrl && !item.isEmbed,
          orElse: () => source,
        );
      } catch (_) {
        return source;
      }
    }
    // Re-mint from the original page whenever we kept it. Re-running the whole
    // event resolution would either reuse the stale URL (the source is no
    // longer an embed) or spend the budget on every other source.
    final embedUrl = source.embedUrl;
    if (embedUrl != null && embedUrl.isNotEmpty && embedUrl != source.url) {
      final embed = source.copyWith(
        url: embedUrl,
        headers: source.embedHeaders ?? const <String, String>{},
        isEmbed: true,
        kind: StreamKind.embed,
        requiresDrm: false,
      );
      try {
        final fresh = await _resolveOne(embed)
            .timeout(const Duration(seconds: 26));
        if (fresh != null && fresh.hasUrl && !fresh.isEmbed) return fresh;
        if (fresh == null &&
            lastError != null &&
            _isResolutionFailure(lastError!)) {
          _deadUntil['${source.providerId}|${source.url}'] = DateTime.now().add(
            _deadCooldown,
          );
        }
      } catch (error) {
        lastError = 'resolve-at-play: $error';
      }
    }

    if (refreshableProviderIds.contains(source.providerId)) {
      try {
        final all = await resolve(event, timeout: const Duration(seconds: 26));
        final fresh = all.where(
          (candidate) =>
              candidate.id == source.id &&
              candidate.hasUrl &&
              !candidate.isEmbed,
        );
        if (fresh.isNotEmpty) return fresh.first;
      } catch (_) {}
    }
    return resolveSource(event, source);
  }

  Future<StreamSource> resolveSource(
    SportEvent event,
    StreamSource source,
  ) async {
    if (!source.hasUrl) {
      // Lazy channel files need the event to find their source.
      final all = await resolve(event);
      final same = all.where((candidate) => candidate.id == source.id);
      return same.firstWhere(
        (candidate) => candidate.hasUrl && !candidate.isEmbed,
        orElse: () => all.firstWhere(
          (candidate) => candidate.hasUrl && !candidate.isEmbed,
          orElse: () => source,
        ),
      );
    }
    if (source.isEmbed) {
      final resolved = await _resolveOne(source);
      if (resolved == null &&
          lastError != null &&
          _isResolutionFailure(lastError!)) {
        _deadUntil['${source.providerId}|${source.url}'] = DateTime.now().add(
          _deadCooldown,
        );
      }
      return resolved ?? source;
    }
    return source;
  }

  Future<StreamSource?> _resolveOne(StreamSource source) async {
    if (!source.isEmbed || !source.hasUrl) return null;
    // Batch resolution reuses one shared error string; reset it per source so
    // one provider's failure is not reported as another's.
    lastError = null;
    final cooldownKey = '${source.providerId}|${source.url}';
    final deadUntil = _deadUntil[cooldownKey];
    if (deadUntil != null && DateTime.now().isBefore(deadUntil)) {
      lastError = 'source suppressed until ${deadUntil.toIso8601String()}';
      return null;
    }

    try {
      switch (source.providerId) {
        case 'ak47':
          return _rememberOptional(source, await ak47.resolve(source));
        case 'cricify':
        case 'livxow':
        case 'playfy':
        case 'playztv':
        case 'sktech':
        case 'sportzx2':
        case 'crexify':
        case 'geesports':
        case 'aksports':
          final resolved = await sportify.resolve(source);
          if (resolved == null) lastError = sportify.lastError;
          return _rememberOptional(source, resolved);
        case 'dudetv':
        case 'sportzx':
          // Resolved from the event's channel feed, not from a per-source page.
          return null;
      }
      // If the page needs JS, let the hidden WebView observe its media request.
      final probe = await webViewProbe.probe(source.url);
      String? media = probe['direct']?.toString();
      final urls = probe['urls'];
      if (media == null && urls is List) {
        for (final value in urls) {
          final text = value.toString();
          if (text.contains('.m3u8')) {
            media = text;
            break;
          }
        }
      }
      if (media != null && media.startsWith('http')) {
        final origin = Uri.tryParse(source.url)?.origin ?? '';
        return _remember(
          source,
          source.copyWith(
            url: media,
            headers: <String, String>{
              'User-Agent': StreamHeaderParser.browserUa,
              if (origin.isNotEmpty) 'Referer': '$origin/',
            },
            kind: StreamKind.hls,
            isEmbed: false,
          ),
        );
      }
      lastError = webViewProbe.lastError ?? 'no media URL in embed page';
      return null;
    } catch (error) {
      lastError ??= '$error';
      if (_isResolutionFailure(error)) {
        _deadUntil[cooldownKey] = DateTime.now().add(_deadCooldown);
      }
      debugPrint('[resolve] ${source.providerId}: $error');
      return null;
    }
  }

  /// Keep the provider page so a short-lived token can be re-minted when the
  /// user actually opens the stream.
  static StreamSource _remember(StreamSource original, StreamSource resolved) {
    return resolved.copyWith(
      embedUrl: original.embedUrl ?? original.url,
      embedHeaders: original.embedHeaders ?? original.headers,
    );
  }

  static StreamSource? _rememberOptional(
    StreamSource original,
    StreamSource? resolved,
  ) {
    return resolved == null ? null : _remember(original, resolved);
  }
}
