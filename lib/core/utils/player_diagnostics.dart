import 'dart:convert';

/// Keeps the last player failures so they can be shown in full instead of a
/// truncated `ExoPlaybackException: Source error` message.
abstract final class PlayerDiagnostics {
  static const int maxEntries = 100;
  static final List<PlayerFailure> failures = <PlayerFailure>[];

  static void record({
    required String provider,
    required String name,
    required String url,
    required Map<String, String> headers,
    required Object? error,
    String? eventId,
    String? sourceId,
    String? stage,
    String? attempt,
    String? backend,
    int? elapsedMs,
    StackTrace? stackTrace,
  }) {
    failures.insert(
      0,
      PlayerFailure(
        at: DateTime.now(),
        provider: provider,
        name: name,
        url: url,
        headers: Map<String, String>.from(headers),
        error: error?.toString() ?? 'Unknown error',
        eventId: eventId,
        sourceId: sourceId,
        stage: stage,
        attempt: attempt,
        backend: backend,
        elapsedMs: elapsedMs,
        stackTrace: stackTrace?.toString(),
      ),
    );
    if (failures.length > maxEntries) {
      failures.removeRange(maxEntries, failures.length);
    }
  }

  static void clear() => failures.clear();

  static String describeLatest() => failures.isEmpty
      ? 'No playback failures recorded yet.'
      : failures.first.full;

  static String export() => jsonEncode(
    failures
        .map(
          (failure) => <String, dynamic>{
            'at': failure.at.toIso8601String(),
            'provider': failure.provider,
            'name': failure.name,
            'url': failure.url,
            'headers': failure.headers,
            'error': failure.error,
            'eventId': failure.eventId,
            'sourceId': failure.sourceId,
            'stage': failure.stage,
            'attempt': failure.attempt,
            'backend': failure.backend,
            'elapsedMs': failure.elapsedMs,
            'stackTrace': failure.stackTrace,
          },
        )
        .toList(),
  );
}

class PlayerFailure {
  const PlayerFailure({
    required this.at,
    required this.provider,
    required this.name,
    required this.url,
    required this.headers,
    required this.error,
    this.eventId,
    this.sourceId,
    this.stage,
    this.attempt,
    this.backend,
    this.elapsedMs,
    this.stackTrace,
  });

  final DateTime at;
  final String provider;
  final String name;
  final String url;
  final Map<String, String> headers;
  final String error;
  final String? eventId;
  final String? sourceId;
  final String? stage;
  final String? attempt;
  final String? backend;
  final int? elapsedMs;
  final String? stackTrace;

  String get reason {
    final text = error.toLowerCase();
    // Check the detailed preflight/relay evidence before the generic player
    // message; ExoPlayer often reports only "Source error" for all of these.
    if (text.contains('safebrowse') || text.contains('safe browsing')) {
      return 'The network redirected the request to a SafeBrowse/block page. '
          'This is a network-path failure, not a playlist parser failure.';
    }
    if (text.contains('wrong_version_number') ||
        text.contains('handshakeexception') ||
        text.contains('tls handshake')) {
      return 'The TLS handshake failed or reached an intercepted/non-TLS '
          'endpoint. Certificate validation was not disabled.';
    }
    if (text.contains('410') || text.contains('gone')) {
      return 'The upstream reports 410 Gone; this feed was removed.';
    }
    if (text.contains('404') || text.contains('not found')) {
      return 'The stream URL is dead or expired (404).';
    }
    if (text.contains('403') || text.contains('forbidden')) {
      return 'The CDN returned 403 — the Referer/Origin headers or token were '
          'rejected. See the preflight attempts below for the exact hop.';
    }
    if (text.contains('timeout') || text.contains('timed out')) {
      return 'The upstream did not answer within the attempt budget. The '
          'per-stage timings below identify where it stalled.';
    }
    if (text.contains('clearkey') || text.contains('drm')) {
      return 'This stream is encrypted and ClearKey is unavailable in this build.';
    }
    if (text.contains('source error')) {
      return 'The stream server refused the request. Usually an expired token, '
          'a missing Referer/Origin header, or a Media3 version mismatch.';
    }
    return 'The player could not open this stream.';
  }

  String get host {
    final uri = Uri.tryParse(url);
    return uri == null ? url : '${uri.host}${uri.path}';
  }

  String get full {
    final buffer = StringBuffer()
      ..writeln('Time: ${at.toIso8601String()}')
      ..writeln('Source: $provider — $name');
    if (eventId != null) buffer.writeln('Event ID: $eventId');
    if (sourceId != null) buffer.writeln('Source ID: $sourceId');
    if (stage != null) buffer.writeln('Stage: $stage');
    if (attempt != null) buffer.writeln('Attempt: $attempt');
    if (backend != null) buffer.writeln('Backend: $backend');
    if (elapsedMs != null) buffer.writeln('Elapsed: ${elapsedMs}ms');
    buffer
      ..writeln('Why: $reason')
      ..writeln('URL: $host')
      ..writeln('Headers: ${headers.keys.join(', ')}')
      ..writeln('Raw: $error');
    if (stackTrace != null && stackTrace!.trim().isNotEmpty) {
      buffer.writeln('Stack:\n$stackTrace');
    }
    return buffer.toString();
  }
}
