import 'dart:convert';

import '../../core/network/api_client.dart';
import '../../core/utils/stream_header_parser.dart';
import '../models/highlight.dart';

/// SoccerHighlightsHD (WordPress + `shda/v1` theme) highlights catalogue.
///
/// The listing is two unauthenticated WP REST pages (`_embed=1`, 100/page),
/// newest first, so all ~170 recaps load without touching 170 detail pages.
/// Each card's title/thumbnail/date come from the REST post; the playable
/// video is resolved lazily from the post's detail page when the user taps it.
abstract final class SoccerHighlightsHDRepository {
  static const String base = 'https://soccerhighlightshd.com';
  static const String _posts =
      '$base/wp-json/wp/v2/posts?_embed=1&per_page=100&page=';

  static Map<String, String> get _headers => <String, String>{
    'User-Agent': StreamHeaderParser.browserUa,
    'Accept': 'application/json',
    'Referer': '$base/',
  };

  /// Fetches every SoccerHighlightsHD recap, newest first.
  static Future<List<HighlightItem>> fetchHighlights(ApiClient api) async {
    final posts = <Map<String, dynamic>>[];
    for (var page = 1; page <= 10; page++) {
      String text;
      try {
        text = await api.getText('$_posts$page', headers: _headers);
      } catch (_) {
        // A transient failure on a later page must keep earlier recaps.
        break;
      }
      final decoded = jsonDecode(text);
      if (decoded is! List || decoded.isEmpty) break;
      for (final row in decoded) {
        if (row is Map<String, dynamic>) posts.add(row);
      }
      if (decoded.length < 100) break;
    }
    final items = <HighlightItem>[];
    for (final post in posts) {
      final id = post['id']?.toString();
      final link = post['link']?.toString();
      if (id == null ||
          id.isEmpty ||
          link == null ||
          !link.startsWith('http')) {
        continue;
      }
      final title = _text(post['title']);
      if (title.isEmpty) continue;
      final thumbnail = _featuredImage(post);
      final publishedAt = _parseDate(post['date']?.toString());
      items.add(
        HighlightItem(
          id: 'shd:$id',
          title: title,
          sources: [
            HighlightSource(
              provider: HighlightProvider.soccerhighlightshd,
              sourceUrl: link,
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
    // WP returns newest first; sort explicitly so a page order change can
    // never push older recaps above the latest ones.
    items.sort(
      (a, b) => (b.publishedAt?.millisecondsSinceEpoch ?? 0).compareTo(
        a.publishedAt?.millisecondsSinceEpoch ?? 0,
      ),
    );
    return items;
  }

  /// Parses the video URL and duration out of a SoccerHighlightsHD detail page.
  /// Supports all four formats used by the site: `data-hls`, embed iframe,
  /// h5vp `data-attributes` source, and raw `.m3u8`/`.mp4` in the page.
  static ({String url, int? durationSeconds})? parseDetailVideo(String html) {
    final decoded = _unescape(html);
    final duration = _parseDuration(html);

    final dataHls = RegExp(r'data-hls="([^"]+)"').firstMatch(decoded);
    if (dataHls != null) {
      final url = dataHls.group(1)!.trim();
      if (url.startsWith('http')) return (url: url, durationSeconds: duration);
    }

    final embed = RegExp(
      r'<div class="player player-embed">[\s\S]*?<iframe[^>]*src="([^"]+)"',
    ).firstMatch(decoded);
    if (embed != null) {
      final url = embed.group(1)!.trim();
      if (url.startsWith('http')) return (url: url, durationSeconds: duration);
    }

    final h5vp = RegExp(r'data-attributes="([^"]+)"').firstMatch(html);
    if (h5vp != null) {
      try {
        final attrs = jsonDecode(_unescape(h5vp.group(1)!));
        final source = attrs is Map ? attrs['source']?.toString() : null;
        if (source != null && source.startsWith('http')) {
          return (url: source, durationSeconds: duration);
        }
      } catch (_) {}
    }

    final rawMedia = RegExp(
      r'https://[^\s"<>\\]+\.(?:m3u8|mp4)(?:\?[^\s"<>\\]*)?',
    ).firstMatch(decoded);
    if (rawMedia != null) {
      return (url: rawMedia.group(0)!, durationSeconds: duration);
    }
    return null;
  }

  static String _unescape(String value) => value
      .replaceAll('&#038;', '&')
      .replaceAll('&amp;', '&')
      .replaceAll('\\/', '/')
      .replaceAll('&quot;', '"');

  static int? _parseDuration(String html) {
    final ld = RegExp(r'"duration"\s*:\s*"PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?"')
        .firstMatch(html);
    if (ld != null) {
      final hours = int.tryParse(ld.group(1) ?? '0') ?? 0;
      final minutes = int.tryParse(ld.group(2) ?? '0') ?? 0;
      final seconds = int.tryParse(ld.group(3) ?? '0') ?? 0;
      final total = hours * 3600 + minutes * 60 + seconds;
      if (total > 0) return total;
    }
    final mmeta = RegExp(r'Highlights\s+(\d+):(\d+)').firstMatch(html);
    if (mmeta != null) {
      final minutes = int.tryParse(mmeta.group(1) ?? '');
      final seconds = int.tryParse(mmeta.group(2) ?? '');
      if (minutes != null && seconds != null) return minutes * 60 + seconds;
    }
    return null;
  }

  static String? _featuredImage(Map<String, dynamic> post) {
    final embedded = post['_embedded'] ?? post['_embed'];
    final media = embedded is Map ? embedded['wp:featuredmedia'] : null;
    final first = media is List && media.isNotEmpty
        ? (media.first is Map ? media.first as Map<String, dynamic> : null)
        : null;
    if (first == null) return null;
    final details = first['media_details'];
    final sizes = details is Map ? details['sizes'] : null;
    if (sizes is Map) {
      for (final key in <String>['shda-card', 'medium_large', 'large']) {
        final url = (sizes[key] as Map?)?['source_url']?.toString();
        if (url != null && url.startsWith('http')) return url;
      }
    }
    final source = first['source_url']?.toString();
    return source != null && source.startsWith('http') ? source : null;
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      // WP `date` has no zone suffix; treat it as UTC (matches `date_gmt`
      // within the site's offset and keeps ordering deterministic).
      final text = raw.endsWith('Z') || raw.contains(RegExp(r'[+-]\d\d:\d\d$'))
          ? raw
          : '${raw}Z';
      return DateTime.parse(text).toUtc();
    } catch (_) {
      return null;
    }
  }

  static String _text(Object? field) {
    if (field == null) return '';
    if (field is List && field.isNotEmpty) field = field.first;
    final rendered = field is Map
        ? field['rendered']?.toString() ?? ''
        : field.toString();
    return _unescape(rendered.replaceAll(RegExp(r'<[^>]+>'), '')).trim();
  }
}
