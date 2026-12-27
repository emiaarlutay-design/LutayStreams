import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/utils/stream_header_parser.dart';
import '../../../data/models/stream_source.dart';
import '../../../data/sources/sportify_specs.dart';
import '../../../data/sources/sportify_source.dart';

/// Resolves a sportify-api provider's `scheme://path` placeholder into a real
/// HLS URL with its headers, at the moment the user opens the source.
class SportifyResolver {
  SportifyResolver(this._api, this._endpoints);

  final ApiClient _api;
  final SportifyEndpoints _endpoints;

  /// Last failure, surfaced in playback diagnostics.
  String? lastError;

  Future<StreamSource?> resolve(StreamSource source) async {
    lastError = null;
    final spec = SportifySpecs.byId(source.providerId);
    if (spec == null) return null;
    // A direct URL already present on the source needs no detail fetch.
    if (source.url.startsWith('http') && !source.isEmbed) return source;
    final urls = await _candidateUrls(source, spec);
    if (urls == null) return null;

    // Race every candidate base in parallel. Sequentially, one dead or slow
    // base burns its full 30 s Dio timeout (plus the 45 s timeout retry in
    // ApiClient) and the player gives up at its 22 s cap before the good
    // base is even tried — Cricify resolution always timed out this way.
    // First success wins; each attempt is bounded at 15 s.
    final completer = Completer<StreamSource?>();
    var pending = urls.length;
    for (final url in urls) {
      () async {
        StreamSource? resolved;
        try {
          final candidates = await _attemptCandidates(
            url,
            source,
            spec,
          ).timeout(const Duration(seconds: 15));
          if (candidates.isNotEmpty) {
            resolved = _pickCandidate(candidates, source);
          }
        } catch (error) {
          lastError = 'failed $url: $error';
        }
        if (resolved != null && !completer.isCompleted) {
          completer.complete(resolved);
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      }();
    }
    return completer.future;
  }

  /// Resolves every playable channel in the detail file (HLS and ClearKey
  /// DASH), each named after its feed title. Used to expand SportzX (API)
  /// placeholders into the same per-channel source list the official app
  /// shows (WILLOW FHD, FANCODE FHD, …).
  Future<List<StreamSource>> resolveAll(StreamSource source) async {
    lastError = null;
    final spec = SportifySpecs.byId(source.providerId);
    if (spec == null) return const <StreamSource>[];
    if (source.url.startsWith('http') && !source.isEmbed) {
      return <StreamSource>[source];
    }
    final urls = await _candidateUrls(source, spec);
    if (urls == null) return const <StreamSource>[];

    final completer = Completer<List<StreamSource>>();
    var pending = urls.length;
    for (final url in urls) {
      () async {
        List<StreamSource> found = const <StreamSource>[];
        try {
          found = await _attemptCandidates(
            url,
            source,
            spec,
          ).timeout(const Duration(seconds: 15));
        } catch (error) {
          lastError = 'failed $url: $error';
        }
        if (found.isNotEmpty && !completer.isCompleted) {
          completer.complete(found);
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.complete(const <StreamSource>[]);
        }
      }();
    }
    return completer.future;
  }

  Future<List<String>?> _candidateUrls(
    StreamSource source,
    SportifySpec spec,
  ) async {
    final path = spec.pathResolver(source.url);
    if (path == null) {
      lastError = 'no detail path derived from ${source.url}';
      return null;
    }
    final bases = await _endpoints.bases(spec);
    final urls = <String>[];

    if (spec.id == 'sportzx2') {
      for (final base in bases) {
        urls.add('$base/channels/$path.json');
        urls.add('$base/channels/${path}e.json');
      }
    } else {
      for (final base in bases) {
        urls.add(path.startsWith('http') ? path : '$base/$path');
      }
    }
    if (spec.id == 'sktech' || spec.id == 'livxow' || spec.id == 'playztv') {
      // These APIs omit the extension on some slugs. Upstream retries .txt.
      if (!path.contains('.')) {
        for (final base in bases) {
          urls.add('$base/$path.txt');
        }
      }
    }
    if (urls.isEmpty) {
      lastError = 'no candidate detail endpoints (path=$path)';
      return null;
    }
    return urls;
  }

  /// Picks the candidate for single-source resolution: the channel the
  /// caller asked for (by [StreamSource.channelName]) when present, else
  /// the first HLS, else the first ClearKey DASH. Caller naming is kept so
  /// existing single-source pickers are unchanged.
  static StreamSource _pickCandidate(
    List<StreamSource> candidates,
    StreamSource source,
  ) {
    StreamSource? picked;
    final wanted = _normalizeName(source.channelName ?? '');
    if (wanted.isNotEmpty) {
      for (final candidate in candidates) {
        if (_normalizeName(candidate.channelName ?? candidate.name) == wanted) {
          picked = candidate;
          break;
        }
      }
    }
    picked ??= candidates.firstWhere(
      (candidate) => candidate.kind == StreamKind.hls,
      orElse: () => candidates.first,
    );
    return picked.copyWith(name: source.name, channelName: source.channelName);
  }

  static String _normalizeName(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim();

  Future<List<StreamSource>> _attemptCandidates(
    String url,
    StreamSource source,
    SportifySpec spec,
  ) async {
    try {
      final text = await _api.getText(
        url,
        headers: <String, String>{'User-Agent': spec.userAgent},
      );
      String encrypted = text;
      if (spec.envelopeKey != null) {
        final envelope = jsonDecode(text);
        if (envelope is Map) {
          final value = envelope[spec.envelopeKey]?.toString();
          if (value == null || value.isEmpty) {
            return const <StreamSource>[];
          }
          encrypted = value;
        }
      }
      final decoded = jsonDecode(spec.decrypt(encrypted));
      final items = decoded is List
          ? decoded
          : decoded is Map
          ? (decoded['streamUrls'] ??
                decoded['streams'] ??
                decoded['data'] ??
                decoded['channels'] ??
                const <dynamic>[])
          : const <dynamic>[];
      if (items is! List) {
        lastError = 'unexpected stream payload: ${decoded.runtimeType}';
        return const <StreamSource>[];
      }
      if (items.isEmpty) {
        lastError = 'empty stream list from $url';
        return const <StreamSource>[];
      }

      final attempted = <String>[];
      final candidates = <StreamSource>[];
      final seenCandidates = <String>{};
      for (final item in items) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        var link = _first(map, const <String>[
          'link',
          'url',
          'stream_url',
          'webLink',
          'streamUrl',
        ]);

        if (link == null || !link.startsWith('http')) {
          final tokenApi =
              (map['tokenApi'] ?? map['token_api'])?.toString() ?? '';
          if (tokenApi.isNotEmpty) {
            link = await _resolveTokenApi(tokenApi);
          }
        }
        if (link == null) continue;
        final pipe = link.indexOf('|');
        link = pipe > 0
            ? '${normalizeUrl(link.substring(0, pipe))}${link.substring(pipe)}'
            : normalizeUrl(link);
        if (!link.startsWith('http')) {
          attempted.add(link.substring(0, link.length.clamp(0, 80)));
          lastError = 'non-http stream URL: $link';
          continue;
        }
        final lower = link.toLowerCase();
        final isDash = lower.contains('.mpd') || lower.contains('/dash/');
        // ClearKey DASH entries (type 1 + kid:key `api`) are playable via a
        // ClearKey session; unkeyed DASH stays skipped.
        final api = map['api']?.toString() ?? '';
        final itemType = map['type']?.toString() ?? '';
        final isClearKeyDash =
            lower.contains('.mpd') &&
            api.isNotEmpty &&
            (StreamHeaderParser.isDrmType(itemType) || api.contains(':'));
        // iOS cannot play DASH (even ClearKey); Android keeps ClearKey DASH.
        if (isDash &&
            (defaultTargetPlatform == TargetPlatform.iOS || !isClearKeyDash)) {
          continue;
        }
        // Placeholder values in upstream feeds ("no_link", "Ok", "null")
        // must never become playable-looking URLs.
        if (!_validLink(link)) {
          lastError =
              'invalid stream link: ${link.substring(0, link.length.clamp(0, 80))}';
          continue;
        }
        final parsed = StreamHeaderParser.parse(link);
        link = parsed.url;
        final headers = <String, String>{...parsed.headers};
        final rawHeaders = map['headers'];
        if (rawHeaders is Map) {
          for (final entry in rawHeaders.entries) {
            headers[entry.key.toString()] = entry.value.toString();
          }
        }
        final title = _first(map, const <String>['title', 'name']) ?? '';
        final candidate = source.copyWith(
          id: title.isNotEmpty ? '${source.id}:$title' : null,
          name: title.isNotEmpty ? title : null,
          channelName: title.isNotEmpty ? title : null,
          url: link,
          headers: headers,
          kind: isClearKeyDash ? StreamKind.dash : StreamKind.hls,
          requiresDrm: isClearKeyDash,
          drmLicense: isClearKeyDash ? api : null,
          isEmbed: false,
        );
        if (seenCandidates.add('${candidate.url}|${candidate.name}')) {
          candidates.add(candidate);
        }
      }
      if (candidates.isEmpty) {
        lastError =
            'no playable HLS in stream list from $url; links: '
            '${attempted.take(4).join(', ')}';
        return const <StreamSource>[];
      }
      return candidates;
    } catch (error) {
      lastError = 'failed $url: $error';
      return const <StreamSource>[];
    }
  }

  /// Feed links frequently arrive as `//host//playlist//x` or with a mangled
  /// `https:////host` scheme. Rebuild the URI before Dart's Uri parser sees it.
  static bool _validLink(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host.contains(' ')) return false;
    if (!host.contains('.')) return false;
    if (host.contains('no_link') || host.endsWith('.m3u8')) return false;
    return !<String>{
      'no_link',
      'ok',
      'null',
      'none',
      'n/a',
      'example.com',
    }.contains(host);
  }

  static String normalizeUrl(String raw) {
    var text = raw.trim().replaceAll(r'\/', '/');
    final match = RegExp(
      r'^(https?:)?/*([^/\s]+)(/.*)?$',
      caseSensitive: false,
    ).firstMatch(text);
    if (match != null) {
      final scheme = match.group(1)?.toLowerCase() ?? 'https:';
      final host = match.group(2)!;
      final path = (match.group(3) ?? '').replaceAll(RegExp(r'/+'), '/');
      text = '$scheme//$host$path';
    }
    return text;
  }

  Future<String?> _resolveTokenApi(String apiUrl) async {
    try {
      final body = await _api.getText(apiUrl);
      final match = RegExp(r'''https?://[^\s"']+\.m3u8[^\s"']*''')
          .firstMatch(body);
      if (match != null) return match.group(0);
    } catch (_) {}
    return null;
  }

  static String? _first(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key]?.toString().trim();
      if (value != null && value.isNotEmpty && value != 'null') return value;
    }
    return null;
  }
}
