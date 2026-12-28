import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/network/api_client.dart';
import '../../core/network/dami_tv_proxy.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../core/utils/string_utils.dart';
import '../../domain/services/resolvers/webview_embed_resolver.dart';
import '../models/highlight.dart';
import '../models/stream_source.dart';
import 'soccer_highlights_hd_repository.dart';

final highlightsRepositoryProvider = Provider<HighlightsRepository>((ref) {
  return HighlightsRepository(ref.watch(apiClientProvider));
});

/// Match recaps from soccerhighlightshd.com and timesoccertv.com.
///
/// SoccerHighlightsHD provides the full catalogue (title, featured image and
/// date); Time Soccer TV fills gaps and adds a second switchable source for
/// the same match. Playable video URLs are resolved lazily when opened.
class HighlightsRepository {
  HighlightsRepository(this._api);

  final ApiClient _api;

  /// Why the most recent [resolveHighlight] failed, for diagnostics.
  String? lastResolveError;

  static const String _playerUa = StreamHeaderParser.browserUa;
  static final RegExp _highlightWord = RegExp(
    r'highlight',
    caseSensitive: false,
  );
  static final RegExp _replayWord = RegExp(
    r'full\s*match|1st\s*half|2nd\s*half|trophy|ceremony',
    caseSensitive: false,
  );

  Future<List<HighlightItem>> fetchHighlights() async {
    final results = await Future.wait<List<HighlightItem>>([
      SoccerHighlightsHDRepository.fetchHighlights(_api)
          .catchError((Object _) => <HighlightItem>[]),
      _timeSoccer().catchError((Object _) => <HighlightItem>[]),
    ]);
    final merged = _mergeByMatch(results.expand((items) => items).toList());
    merged.sort((a, b) {
      final aTime = a.publishedAt?.millisecondsSinceEpoch ?? 0;
      final bTime = b.publishedAt?.millisecondsSinceEpoch ?? 0;
      return bTime.compareTo(aTime);
    });
    return merged;
  }

  /// Both sites often have the same fixture. Show it as one card with two
  /// switchable sources instead of two separate tiles. SoccerHighlightsHD's
  /// title/thumbnail win when present, with Time Soccer TV as fallback.
  static List<HighlightItem> _mergeByMatch(List<HighlightItem> items) {
    final groups = <String, List<HighlightItem>>{};
    for (final item in items) {
      groups
          .putIfAbsent(_matchKey(item.title), () => <HighlightItem>[])
          .add(item);
    }
    return groups.values.map((group) {
      // Highest provider index first (SoccerHighlightsHD before TSTV).
      final ordered = group.toList()
        ..sort(
          (a, b) => b.preferredSource.provider.index.compareTo(
            a.preferredSource.provider.index,
          ),
        );
      final preferred = ordered.first;
      final shd = ordered.firstWhere(
        (item) =>
            item.preferredSource.provider ==
            HighlightProvider.soccerhighlightshd,
        orElse: () => preferred,
      );
      final tstv = ordered.firstWhere(
        (item) =>
            item.preferredSource.provider == HighlightProvider.timesoccertv,
        orElse: () => preferred,
      );
      // Title: SHD first, TSTV only if SHD lacks one.
      final title = shd.title.isNotEmpty ? shd.title : tstv.title;
      // Image: SHD first, TSTV featured image when SHD has none.
      final thumbnail =
          _firstImage(shd.thumbnail) ??
          _firstImage(tstv.thumbnail) ??
          _firstImage(preferred.thumbnail);
      final matchDay = ordered
          .map((item) => item.publishedAt)
          .firstWhere((date) => date != null, orElse: () => null);
      final dates = group
          .map((item) => item.publishedAt)
          .whereType<DateTime>()
          .toList();
      dates.sort();
      return HighlightItem(
        id: preferred.id,
        title: title,
        sources: [for (final item in ordered) item.preferredSource],
        league:
            shd.league ??
            group
                .map((item) => item.league)
                .firstWhere(
                  (value) => value != null && value.isNotEmpty,
                  orElse: () => null,
                ),
        thumbnail: thumbnail,
        publishedAt: matchDay ?? (dates.isEmpty ? null : dates.last),
      );
    }).toList();
  }

  static String? _firstImage(String? value) =>
      value != null && value.isNotEmpty ? value : null;

  static String _matchKey(String title) {
    final teams = StringUtils.teamsFromTitle(title);
    if (teams.$1 != null && teams.$2 != null) {
      final names = <String>[_teamPart(teams.$1!), _teamPart(teams.$2!)]
        ..sort();
      if (names.every((name) => name.isNotEmpty)) {
        return 'teams:${names.join('|')}';
      }
    }
    return 'title:${StringUtils.normalize(title)}';
  }

  /// Titles often append "Full Match & Highlights" to the away team; strip
  /// that tail so both sites agree on the same fixture.
  static String _teamPart(String value) => StringUtils.normalize(
    StringUtils.cleanFeedText(value)
        .replaceFirst(
          RegExp(
            r'\s*(?:full\s*match|replay|highlights?|&|and)\b.*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim(),
  );

  // ---------------------------------------------------------------------------
  // timesoccertv.com — WordPress REST API, highlights tag (43).
  // ---------------------------------------------------------------------------

  Future<List<HighlightItem>> _timeSoccer() async {
    final uri = Uri.https('timesoccertv.com', '/wp-json/wp/v2/posts', {
      'categories': '4',
      'tags': '43',
      'per_page': '40',
      '_embed': '',
    });
    final raw = await _api.getJsonList(
      uri.toString(),
      headers: <String, String>{
        'User-Agent': _playerUa,
        'Accept': 'application/json',
      },
    );

    final items = <HighlightItem>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final post = Map<String, dynamic>.from(entry);
      final id = _string(post['id']);
      final link = _string(post['link']);
      if (id == null || link == null) continue;
      final title = _text(_field(post['title']));
      if (title.isEmpty || _isJunkShow(title)) continue;

      final embed = selectHighlightEmbed(
        _string(_field(post['content'])) ?? '',
        fallbackTitle: title,
      );
      if (embed == null) continue;
      final thumbnail = _featuredImage(post);
      final publishedAt = DateTime.tryParse(post['date']?.toString() ?? '');

      items.add(
        HighlightItem(
          id: 'tstv:$id',
          title: title,
          sources: [
            HighlightSource(
              provider: HighlightProvider.timesoccertv,
              sourceUrl: embed,
              detailUrl: link,
              thumbnail: thumbnail,
              publishedAt: publishedAt,
            ),
          ],
          thumbnail: thumbnail,
          publishedAt: publishedAt,
        ),
      );
    }
    return items;
  }

  /// Finds the iframe preceded by a heading explicitly naming highlights.
  static String? selectHighlightEmbed(
    String html, {
    required String fallbackTitle,
  }) {
    final tokens = RegExp(
      r'<h[1-4][^>]*>(.*?)</h[1-4]>|<iframe[^>]*?src=["\x27]([^"\x27]+)["\x27][^>]*>',
      caseSensitive: false,
      dotAll: true,
    );
    var heading = '';
    String? firstEmbed;
    for (final match in tokens.allMatches(html)) {
      final inner = match.group(1);
      if (inner != null) {
        heading = _text(inner).toLowerCase();
        continue;
      }
      final url = _absoluteEmbed(match.group(2) ?? '');
      if (url.isEmpty) continue;
      firstEmbed ??= url;
      if (_highlightWord.hasMatch(heading) && !_replayWord.hasMatch(heading)) {
        return url;
      }
    }
    if (firstEmbed != null && _isHighlightShow(fallbackTitle)) {
      return firstEmbed;
    }
    return null;
  }

  static bool _isHighlightShow(String title) {
    final text = title.toLowerCase();
    if (_isJunkShow(title)) return false;
    return RegExp(
      r'highlights?\s+show|match\s+of\s+the\s+day|\bmotd\b|highlights?:|'
      r'netbusters|sportscene',
    ).hasMatch(text);
  }

  static bool _isJunkShow(String title) => RegExp(
    r'post\s+match\s+show|ceremony|football\s+focus|ballon|'
    r'best\s+goals|every\s+goal|live\s+stream',
    caseSensitive: false,
  ).hasMatch(title);

  static const Map<String, String> _htmlHeaders = <String, String>{
    'User-Agent': _playerUa,
    'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  // ---------------------------------------------------------------------------
  // Lazy playable URL resolution — called when the highlight is opened.
  // ---------------------------------------------------------------------------

  Future<StreamSource?> resolveHighlight(
    HighlightItem item, {
    HighlightSource? source,
  }) async {
    final selected = source ?? item.preferredSource;
    return resolveHighlightSource(selected, itemId: item.id, title: item.title);
  }

  /// Resolves one provider source to a playable stream. Called by the player
  /// when a highlight source is opened/switched inside the player.
  Future<StreamSource?> resolveHighlightSource(
    HighlightSource selected, {
    required String itemId,
    String? title,
  }) async {
    lastResolveError = null;
    try {
      final String url;
      var headers = _htmlHeaders;
      int? durationSeconds;
      if (selected.provider == HighlightProvider.soccerhighlightshd) {
        final resolved = await _resolveSoccerHighlightsHd(selected.sourceUrl);
        url = resolved?.url ?? '';
        durationSeconds = resolved?.durationSeconds;
        if (url.isEmpty) {
          lastResolveError ??= 'SoccerHighlightsHD returned no playable URL';
        }
      } else {
        url = await _resolveEmbed(selected.sourceUrl) ?? '';
        if (url.isNotEmpty) {
          durationSeconds = await _playlistDurationSeconds(url, headers);
        }
      }
      if (url.isEmpty) {
        lastResolveError ??=
            '${selected.provider.name} returned no playable URL';
        return null;
      }
      // Extensionless URLs make Media3 mis-sniff the source; route them
      // through the local relay, which serves a stable .m3u8 URL.
      var playUrl = url;
      var playHeaders = headers;
      final urlPath = Uri.tryParse(url)?.path ?? url;
      if (!urlPath.endsWith('.m3u8') &&
          !urlPath.endsWith('.mp4') &&
          !url.contains('127.0.0.1')) {
        try {
          playUrl = await DamiTvProxy.instance.wrap(url, headers: headers);
          playHeaders = <String, String>{'User-Agent': _playerUa};
        } catch (_) {
          // Fall back to the direct URL.
        }
      }
      final baseName = title == null
          ? selected.shortLabel
          : '$title · ${selected.shortLabel}';
      final name = durationSeconds != null && durationSeconds > 0
          ? '$baseName - ${_fmtDuration(durationSeconds)}'
          : baseName;
      if (kDebugMode) {
        debugPrint('[highlight] ${selected.provider.name} resolved: $playUrl');
      }
      return StreamSource(
        id: 'highlight:$itemId:${selected.provider.name}',
        name: name,
        url: playUrl,
        headers: playHeaders,
        kind: StreamKind.hls,
        providerId: 'highlight',
      );
    } catch (error) {
      final text = error.toString();
      lastResolveError ??= text.contains('status code of 404')
          ? 'highlight resolve failed: upstream returned 404'
          : 'highlight resolve failed: $error';
      return null;
    }
  }

  /// Fetches the SHD detail page and extracts a direct HLS/MP4 URL or embeds.
  Future<({String url, int? durationSeconds})?> _resolveSoccerHighlightsHd(
    String detailUrl,
  ) async {
    final html = await _api.getText(detailUrl, headers: _htmlHeaders);
    final parsed = SoccerHighlightsHDRepository.parseDetailVideo(html);
    if (parsed != null) {
      final uri = Uri.tryParse(parsed.url);
      final host = uri?.host.toLowerCase() ?? '';
      // Iframe embeds need a hidden WebView (or an unpacker) to reach media.
      if (host.contains('streamain.com') ||
          host.contains('youtube.com') ||
          host.contains('youtu.be')) {
        final direct = await _probeEmbed(parsed.url);
        if (direct != null) {
          return (url: direct, durationSeconds: parsed.durationSeconds);
        }
        return null;
      }
      return parsed;
    }
    return null;
  }

  Future<String?> _probeEmbed(String embedUrl) async {
    // Streamain embeds carry a signed direct .mp4 in their HTML.
    final host = Uri.tryParse(embedUrl)?.host.toLowerCase() ?? '';
    if (host.contains('streamain.com')) {
      try {
        final html = await _api.getText(embedUrl, headers: _htmlHeaders);
        final url = RegExp(r'https://[^\s"<>\\]+\.mp4[^\s"<>\\]*')
            .firstMatch(html.replaceAll('&amp;', '&'))
            ?.group(0);
        if (url != null && url.startsWith('http')) return url;
      } catch (_) {}
    }
    try {
      final probe = await WebViewEmbedProbe.instance
          .probe(embedUrl)
          .timeout(const Duration(seconds: 12));
      final direct = probe['direct']?.toString();
      if (direct != null && direct.startsWith('http')) return direct;
      final urls = probe['urls'];
      if (urls is List) {
        for (final value in urls) {
          final url = value?.toString() ?? '';
          if (url.startsWith('http') &&
              (url.contains('.m3u8') || url.contains('.mp4'))) {
            return url;
          }
        }
      }
    } catch (_) {}
    return _resolveEmbed(embedUrl);
  }

  Future<String?> _resolveEmbed(String embed) async {
    final uri = Uri.tryParse(embed);
    if (uri == null) return null;
    if (uri.host.contains('ok.ru')) return _resolveOkRu(embed);
    if (uri.host.contains('morencius') ||
        uri.host.contains('vidhide') ||
        uri.host.contains('voe')) {
      return _unpackPacker(await _api.getText(embed, headers: _htmlHeaders));
    }
    return _probeEmbed(embed);
  }

  Future<String?> _resolveOkRu(String embed) async {
    final html = await _api.getText(embed, headers: _htmlHeaders);
    final start = html.indexOf('data-options="');
    if (start < 0) return null;
    final from = start + 'data-options="'.length;
    final end = html.indexOf('"', from);
    if (end < 0) return null;
    final json = jsonDecode(_decodeEntities(html.substring(from, end)));
    if (json is! Map) return null;
    final metadata = json['flashvars']?['metadata'];
    if (metadata is Map) {
      final hls = metadata['hlsManifestUrl']?.toString();
      if (hls != null && hls.contains('.m3u8')) return hls;
      final videos = metadata['videos'];
      if (videos is List) {
        for (final video in videos.reversed) {
          final url = video is Map ? video['url']?.toString() : null;
          if (url != null && url.startsWith('http')) return url;
        }
      }
    }
    return null;
  }

  static int _playlistSeconds(String playlist) =>
      RegExp(r'#EXTINF:([\d.]+)')
          .allMatches(playlist)
          .map((match) => double.tryParse(match.group(1) ?? '') ?? 0)
          .fold<double>(0, (sum, value) => sum + value)
          .round();

  Future<int?> _playlistDurationSeconds(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final text = await _api.getText(url, headers: headers);
      if (text.contains('#EXTM3U') && !text.contains('#EXT-X-STREAM-INF')) {
        final seconds = _playlistSeconds(text);
        return seconds > 0 ? seconds : null;
      }
    } catch (_) {}
    return null;
  }

  static String _fmtDuration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final ss = (seconds % 60).toString().padLeft(2, '0');
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:$ss'
        : '$minutes:$ss';
  }

  /// Unpacks the `eval(function(p,a,c,k,e,d){...})` packer used by VidHide.
  static String? _unpackPacker(String html) {
    final packed = RegExp(
      r"eval\(function\(p,a,c,k,e,d\)\{[\s\S]*?\}\('([\s\S]*?)',(\d+),(\d+),'"
      r"([\s\S]*?)'\.split\('\|'\)",
    ).firstMatch(html);
    if (packed == null) return null;
    final payload = packed.group(1)!;
    final count = int.tryParse(packed.group(3) ?? '') ?? 0;
    final words = packed.group(4)!.split('|');
    var decoded = payload;
    for (var i = count - 1; i >= 0 && i < words.length; i--) {
      decoded = decoded.replaceAll(
        RegExp(r'\b' + _base36(i) + r'\b'),
        words[i],
      );
    }
    final url = RegExp(r'https?://[^"\s]+master[^"\s]*\.m3u8[^"\s]*')
        .firstMatch(decoded)
        ?.group(0);
    if (url != null) return url.replaceAll(r'\/', '/');
    return RegExp(r'https?://[^"\s]+\.m3u8[^"\s]*')
        .firstMatch(decoded)
        ?.group(0);
  }

  static String _base36(int value) {
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
    if (value == 0) return '0';
    var result = '';
    var number = value;
    while (number > 0) {
      result = alphabet[number % 36] + result;
      number ~/= 36;
    }
    return result;
  }

  static String _absoluteEmbed(String url) {
    var value = url.trim();
    if (value.startsWith('//')) value = 'https:$value';
    if (!value.startsWith('http')) return '';
    return value;
  }

  static String _decodeEntities(String value) => value
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(r'\/', '/');

  static String _text(Object? raw) {
    final value = raw?.toString() ?? '';
    return _decodeEntities(
      value
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
    );
  }

  static String? _featuredImage(Map<String, dynamic> post) {
    final media = post['_embedded']?['wp:featuredmedia'];
    if (media is List && media.isNotEmpty && media.first is Map) {
      final first = media.first as Map;
      final sizes = first['media_details']?['sizes'];
      if (sizes is Map) {
        for (final name in const <String>['medium_large', 'large']) {
          final sized = sizes[name];
          if (sized is Map) {
            final url = _string(sized['source_url']);
            if (url != null && url.isNotEmpty) return url;
          }
        }
      }
      final url = _string(first['source_url']);
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  static Object? _field(Object? value) =>
      value is Map ? value['rendered'] : value;

  static String? _string(Object? value) => value?.toString();
}
