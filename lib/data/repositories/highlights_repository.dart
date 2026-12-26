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

final highlightsRepositoryProvider = Provider<HighlightsRepository>((ref) {
  return HighlightsRepository(ref.watch(apiClientProvider));
});

/// Match recaps from timesoccertv.com and hoofoot.net.
///
/// None of the sites serve a direct video URL in its listing, so this
/// repository fetches the recent lists, keeps only entries explicitly
/// labelled as highlights, and resolves the short-lived HLS URL when the
/// user plays it.
class HighlightsRepository {
  HighlightsRepository(this._api);

  final ApiClient _api;

  /// Why the most recent [resolveHighlight] failed, for the UI snackbar and
  /// diagnostics. Null after a successful resolution.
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
      _timeSoccer(),
      _hoofoot(),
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
  /// switchable sources instead of two separate tiles.
  static List<HighlightItem> _mergeByMatch(List<HighlightItem> items) {
    final groups = <String, List<HighlightItem>>{};
    for (final item in items) {
      groups
          .putIfAbsent(_matchKey(item.title), () => <HighlightItem>[])
          .add(item);
    }
    return groups.values.map((group) {
      // Highest provider index first (Hoofoot before Time Soccer TV).
      final ordered = group.toList()
        ..sort(
          (a, b) => b.preferredSource.provider.index.compareTo(
            a.preferredSource.provider.index,
          ),
        );
      final preferred = ordered.first;
      // Thumbnail preference: Time Soccer TV's featured image when the
      // match has one, else the Hoofoot card image (og:image), else the
      // first available provider thumbnail (e.g. home-team logo).
      final tstThumbnail = group
          .where(
            (item) =>
                item.preferredSource.provider == HighlightProvider.timesoccertv,
          )
          .map((item) => item.thumbnail)
          .firstWhere(
            (value) => value != null && value.isNotEmpty,
            orElse: () => null,
          );
      final thumbnail =
          tstThumbnail ??
          ordered
              .where((item) => item.thumbnail != null)
              .map((item) => item.thumbnail)
              .firstWhere((value) => value != null, orElse: () => null) ??
          preferred.thumbnail;
      // Prefer the first available date in provider order.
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
        title: preferred.title,
        sources: [for (final item in ordered) item.preferredSource],
        league:
            group
                .map((item) => item.league)
                .firstWhere(
                  (value) => value != null && value.isNotEmpty,
                  orElse: () => null,
                ) ??
            preferred.league,
        thumbnail: thumbnail,
        publishedAt: matchDay ?? (dates.isEmpty ? null : dates.last),
      );
    }).toList();
  }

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

  /// Timesoccertv titles append "Full Match & Highlights" to the away team;
  /// strip that tail so both sites agree on the same fixture.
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

      items.add(
        HighlightItem(
          id: 'tstv:$id',
          title: title,
          sources: [
            HighlightSource(
              provider: HighlightProvider.timesoccertv,
              sourceUrl: embed,
              detailUrl: link,
              thumbnail: _featuredImage(post),
              publishedAt: DateTime.tryParse(post['date']?.toString() ?? ''),
            ),
          ],
          thumbnail: _featuredImage(post),
          publishedAt: DateTime.tryParse(post['date']?.toString() ?? ''),
        ),
      );
    }
    return items;
  }

  /// Finds the iframe preceded by a heading explicitly naming highlights.
  /// Posts that combine a full match and highlights normally list the full
  /// match first — taking the first iframe would be wrong.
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
    // Highlight shows sometimes have no heading above their single iframe.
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
  // hoofoot.net — ESPN-shaped schedule API + static match pages whose tabs
  // file (XOR-obfuscated JSON) carries sealed EXT/SH highlight tokens.
  // ---------------------------------------------------------------------------

  static const String _hoofootBase = 'https://hoofoot.net';

  static Map<String, String> _hoofootHeaders([String? referer]) =>
      <String, String>{
        'User-Agent': _playerUa,
        'Origin': _hoofootBase,
        'Referer': referer ?? '$_hoofootBase/',
      };

  /// Headers for the lt.hoofoot.net tabs files (same set at resolve time).
  static Map<String, String> _ltHeaders(String pageUrl) => <String, String>{
    ..._hoofootHeaders(pageUrl),
    'Accept': '*/*',
    'Sec-Fetch-Site': 'cross-site',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Dest': 'empty',
  };

  static bool _is404(Object error) =>
      error.toString().contains('status code of 404');

  Future<List<HighlightItem>> _hoofoot() async {
    try {
      final csrf = await _api.getJson(
        '$_hoofootBase/api/csrf',
        headers: _hoofootHeaders(),
      );
      final token = csrf is Map ? csrf['token']?.toString() : null;
      if (token == null || token.isEmpty) return const <HighlightItem>[];

      // Finished matches from yesterday + today (UTC), keyed two ways so
      // homepage page slugs can be matched back to rich API metadata.
      final bySlug = <String, _HoofootMatch>{};
      final byTeams = <String, _HoofootMatch>{};
      final nowUtc = DateTime.now().toUtc();
      for (final day in <DateTime>[
        nowUtc.subtract(const Duration(days: 1)),
        nowUtc,
      ]) {
        final ymd =
            '${day.year.toString().padLeft(4, '0')}'
            '${day.month.toString().padLeft(2, '0')}'
            '${day.day.toString().padLeft(2, '0')}';
        final dynamic data;
        try {
          data = await _api.getJson(
            '$_hoofootBase/api/matches?dates=$ymd',
            headers: <String, String>{
              ..._hoofootHeaders(),
              'X-CSRF-Token': token,
              'Accept': 'application/json',
            },
          );
        } catch (_) {
          // One day failing must not empty the whole provider.
          continue;
        }
        final events = data is Map ? data['events'] : null;
        if (events is! List) continue;
        for (final rawEvent in events.whereType<Map>()) {
          final ev = Map<String, dynamic>.from(rawEvent);
          final status = ev['status'] is Map
              ? (ev['status'] as Map)['type'] is Map
                    ? ((ev['status'] as Map)['type'] as Map)['state']
                    : null
              : null;
          if (status?.toString() != 'post') continue;
          final comps = ev['competitions'];
          if (comps is! List || comps.isEmpty || comps.first is! Map) {
            continue;
          }
          final comp = Map<String, dynamic>.from(comps.first as Map);
          String? homeName, awayName, homeLogo;
          final competitors = comp['competitors'];
          if (competitors is List) {
            for (final c in competitors.whereType<Map>()) {
              final team = c['team'] is Map
                  ? Map<String, dynamic>.from(c['team'] as Map)
                  : <String, dynamic>{};
              final name =
                  team['displayName']?.toString() ?? team['name']?.toString();
              if (c['homeAway'] == 'home') {
                homeName = name;
                homeLogo = team['logo']?.toString();
              } else if (c['homeAway'] == 'away') {
                awayName = name;
              }
            }
          }
          if (homeName == null || awayName == null) continue;
          final season = ev['season'] is Map
              ? Map<String, dynamic>.from(ev['season'] as Map)
              : <String, dynamic>{};
          final match = _HoofootMatch(
            home: homeName,
            away: awayName,
            league:
                comp['altGameNote']?.toString() ?? season['slug']?.toString(),
            logo: homeLogo,
            date: ev['date']?.toString(),
          );
          bySlug['${_slugify(homeName)}-vs-${_slugify(awayName)}'] = match;
          byTeams['${StringUtils.normalize(homeName)}|${StringUtils.normalize(awayName)}'] =
              match;
        }
      }
      if (bySlug.isEmpty) return const <HighlightItem>[];

      // Discover match pages from the homepage AND the /full-matches/
      // archive: the homepage only links today's fixtures, so yesterday's
      // published highlights (whose tabs files exist) would be missed
      // entirely once the homepage rolls over at midnight.
      final html = StringBuffer();
      for (final listUrl in <String>[
        '$_hoofootBase/',
        '$_hoofootBase/full-matches/',
      ]) {
        try {
          html.write(await _api.getText(listUrl, headers: _hoofootHeaders()));
        } catch (_) {
          // One listing source failing must not empty the whole provider.
        }
      }
      if (html.isEmpty) return const <HighlightItem>[];
      final items = <HighlightItem>[];
      final seen = <String>{};
      for (final m in RegExp(
        r'href="(/full-matches/[^"]+-highlights-[^"]+/)"',
      ).allMatches(html.toString())) {
        final path = m.group(1)!;
        if (!seen.add(path)) continue;
        final segments = path.split('/').where((s) => s.isNotEmpty).toList();
        if (segments.length < 3) continue;
        final fileSlug = segments[2];
        final core = fileSlug.replaceFirst(RegExp(r'-highlights-.*$'), '');
        var match = bySlug[core];
        if (match == null) {
          final splitAt = core.indexOf('-vs-');
          if (splitAt > 0) {
            final home = core.substring(0, splitAt).replaceAll('-', ' ');
            final away = core.substring(splitAt + 4).replaceAll('-', ' ');
            match =
                byTeams['${StringUtils.normalize(home)}|${StringUtils.normalize(away)}'];
          }
        }
        if (match == null) continue;
        final pageUrl = '$_hoofootBase$path';
        final publishedAt = DateTime.tryParse(match.date ?? '');
        items.add(
          HighlightItem(
            id: 'hoofoot:$fileSlug',
            title: '${match.home} vs ${match.away}',
            sources: [
              HighlightSource(
                provider: HighlightProvider.hoofoot,
                sourceUrl: pageUrl,
                detailUrl: pageUrl,
                thumbnail: match.logo,
                publishedAt: publishedAt,
              ),
            ],
            league: match.league,
            thumbnail: match.logo,
            publishedAt: publishedAt,
          ),
        );
        if (items.length >= 300) break;
      }

      // Newest first: validation stops once enough playable items are kept,
      // so today's unpublished pages (tabs 404) must not crowd out
      // yesterday's published ones before the cap is reached.
      items.sort(
        (a, b) => (b.publishedAt?.millisecondsSinceEpoch ?? 0).compareTo(
          a.publishedAt?.millisecondsSinceEpoch ?? 0,
        ),
      );

      // Today's match pages are listed before hoofoot publishes their tabs
      // files (the .bin 404s until then). Drop only definitively-unpublished
      // pages (404 or an empty tabs file): bursts against Cloudflare
      // rate-limit easily (429), and dropping everything on transient
      // errors made Hoofoot vanish from the list entirely, so other
      // failures keep the item unvalidated.
      final validated = <HighlightItem>[];
      for (var i = 0; i < items.length; i += 4) {
        if (validated.length >= 60) break;
        final batch = items.skip(i).take(4);
        final results = await Future.wait(
          batch.map((item) async {
            final pageUrl = item.sources.single.sourceUrl;
            final String pageHtml;
            try {
              pageHtml = await _api.getText(
                pageUrl,
                headers: _hoofootHeaders(pageUrl),
              );
            } catch (error) {
              return _is404(error) ? null : item;
            }
            // Prefer the page's og:image (the generated both-crests match
            // card) over the home-team logo used as the initial thumbnail.
            final ogImage = RegExp(r'property="og:image" content="([^"]+)"')
                .firstMatch(pageHtml)
                ?.group(1);
            final HighlightItem usableItem;
            if (ogImage == null || ogImage.isEmpty) {
              usableItem = item;
            } else {
              final source = item.sources.single;
              usableItem = HighlightItem(
                id: item.id,
                title: item.title,
                sources: <HighlightSource>[
                  HighlightSource(
                    provider: source.provider,
                    sourceUrl: source.sourceUrl,
                    detailUrl: source.detailUrl,
                    thumbnail: ogImage,
                    publishedAt: source.publishedAt,
                  ),
                ],
                league: item.league,
                thumbnail: ogImage,
                publishedAt: item.publishedAt,
              );
            }
            final live = RegExp(r'data-live="([^"]+)"')
                .firstMatch(pageHtml)
                ?.group(1);
            if (live == null || live.isEmpty) return usableItem;
            try {
              final bytes = await _api.getBytes(
                'https://lt.hoofoot.net/_c/$live.bin',
                headers: _ltHeaders(pageUrl),
              );
              if (bytes.isEmpty) return null;
            } catch (error) {
              if (_is404(error)) return null;
              return usableItem;
            }
            return usableItem;
          }),
        );
        validated.addAll(results.whereType<HighlightItem>());
      }
      return validated;
    } catch (_) {
      return const <HighlightItem>[];
    }
  }

  static String _slugify(String value) => value
      .toLowerCase()
      .trim()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'-+'), '-');

  /// XOR-decodes an lt.hoofoot.net `_c/<live>.bin` tabs payload:
  /// `byte ^ key[i % len] ^ ((i * 7) & 255)`, key = `hf.lt1|<live>`.
  static List<Map<String, dynamic>> decodeHoofootTabs(
    List<int> bytes,
    String liveName,
  ) {
    final key = utf8.encode('hf.lt1|$liveName');
    final plain = List<int>.generate(
      bytes.length,
      (i) => bytes[i] ^ key[i % key.length] ^ ((i * 7) & 255),
    );
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) return const <Map<String, dynamic>>[];
    final tabs = decoded['tabs'];
    if (tabs is! List) return const <Map<String, dynamic>>[];
    return tabs
        .whereType<Map>()
        .map((tab) => Map<String, dynamic>.from(tab))
        .toList();
  }

  Future<({String url, int? seconds})?> _resolveHoofoot(String pageUrl) async {
    var tabs = const <Map<String, dynamic>>[];
    String? html;
    try {
      html = await _api.getText(pageUrl, headers: _hoofootHeaders(pageUrl));
    } catch (error) {
      lastResolveError = error.toString().contains('status code of 404')
          ? 'hoofoot: match page not found (404)'
          : 'hoofoot: page fetch failed: $error';
    }
    if (html != null) {
      final live = RegExp(r'data-live="([^"]+)"').firstMatch(html)?.group(1);
      if (live == null || live.isEmpty) {
        lastResolveError = 'hoofoot: no data-live on match page';
      } else {
        try {
          final bytes = await _api.getBytes(
            'https://lt.hoofoot.net/_c/$live.bin',
            headers: <String, String>{
              ..._hoofootHeaders(pageUrl),
              'Accept': '*/*',
              'Sec-Fetch-Site': 'cross-site',
              'Sec-Fetch-Mode': 'cors',
              'Sec-Fetch-Dest': 'empty',
            },
          );
          if (bytes.isEmpty) {
            lastResolveError = 'hoofoot: empty tabs file for $live';
          } else {
            tabs = decodeHoofootTabs(bytes, live);
          }
        } catch (error) {
          // Today's match pages are listed before hoofoot publishes their
          // tabs files; the .bin 404s until then. Fall through to the
          // page-sniffing fallback below with a concise reason.
          lastResolveError = error.toString().contains('status code of 404')
              ? 'hoofoot: highlights not published yet (404)'
              : 'hoofoot: tabs fetch failed: $error';
        }
      }
    }

    bool locked(Map<String, dynamic> tab) => tab['l'] == 1 || tab['l'] == true;
    int priority(Map<String, dynamic> tab) {
      final label = (tab['t']?.toString() ?? '').toLowerCase();
      if (label.contains('ext')) return 0;
      if (label.contains('sh')) return 1;
      return 2;
    }

    final candidates = tabs.where((tab) => !locked(tab)).toList()
      ..sort((a, b) => priority(a).compareTo(priority(b)));
    if (candidates.isEmpty) {
      lastResolveError ??= 'hoofoot: no playable (unlocked) tabs';
    }

    // One resolve call for every sealed candidate, in candidate order.
    bool isSealed(String token) =>
        token.startsWith('r2s:') || token.startsWith('us:');
    final seals = <String>[
      for (final tab in candidates)
        if (isSealed(tab['k']?.toString() ?? '')) tab['k'].toString(),
    ];
    Map<String, Object?>? resolved;
    if (seals.isNotEmpty) {
      resolved = await WebViewEmbedProbe.instance.resolveSeals(pageUrl, seals);
      if (resolved == null) {
        lastResolveError =
            'hoofoot: seal resolution failed (${WebViewEmbedProbe.instance.lastError ?? 'webview unavailable'})';
      }
    }
    final ids = resolved?['ids'] is List
        ? (resolved!['ids'] as List).cast<Object?>()
        : const <Object?>[];
    final urls = resolved?['urls'] is List
        ? (resolved!['urls'] as List).cast<Object?>()
        : const <Object?>[];
    var idIndex = 0;
    var urlIndex = 0;

    for (final tab in candidates) {
      final token = tab['k']?.toString() ?? '';
      String? videoId;
      String? directUrl;
      if (token.startsWith('r2:')) {
        videoId = token.substring(3);
      } else if (token.startsWith('r2s:')) {
        if (idIndex < ids.length) videoId = ids[idIndex]?.toString();
        idIndex++;
      } else if (token.startsWith('us:')) {
        if (urlIndex < urls.length) directUrl = urls[urlIndex]?.toString();
        urlIndex++;
      }
      if (directUrl != null &&
          directUrl.startsWith('http') &&
          directUrl.contains('.m3u8')) {
        return (
          url: directUrl,
          seconds: await _playlistDurationSeconds(
            directUrl,
            _hoofootHeaders(pageUrl),
          ),
        );
      }
      if (videoId != null && videoId.isNotEmpty) {
        return await _hoofootVideo(videoId, pageUrl);
      }
    }

    // Last resort: let the match page's own player resolve a tab and sniff
    // the DailyVid playlist URL it requests in the hidden WebView.
    try {
      final sniffed = await WebViewEmbedProbe.instance.probe(pageUrl);
      final urls = sniffed['urls'];
      if (urls is List) {
        for (final raw in urls) {
          final url = raw.toString();
          if (url.contains('dailyvid.click') && url.contains('.m3u8')) {
            return (
              url: url,
              seconds: await _playlistDurationSeconds(
                url,
                _hoofootHeaders(pageUrl),
              ),
            );
          }
        }
      }
      final direct = sniffed['direct']?.toString();
      if (direct != null &&
          direct.contains('dailyvid.click') &&
          direct.contains('.m3u8')) {
        return (
          url: direct,
          seconds: await _playlistDurationSeconds(
            direct,
            _hoofootHeaders(pageUrl),
          ),
        );
      }
    } catch (_) {
      // Keep the seal-resolution error already recorded above.
    }
    lastResolveError ??= 'hoofoot: no master playlist resolved';
    return null;
  }

  Future<({String url, int? seconds})> _hoofootVideo(
    String videoId,
    String pageUrl,
  ) async {
    final base = 'https://cdn.dailyvid.click/videos/$videoId/';
    var master = 'master.m3u8';
    int? seconds;
    try {
      final bucket = DateTime.now().millisecondsSinceEpoch ~/ 600000;
      final info = await _api.getJson(
        '${base}index.json?t=$bucket',
        headers: _hoofootHeaders(pageUrl),
      );
      if (info is Map) {
        final name = info['master']?.toString();
        if (name != null && name.isNotEmpty) master = name;
        final duration = info['duration'];
        if (duration is num) seconds = duration.toInt();
      }
    } catch (_) {
      // index.json is optional: master.m3u8 is the documented default.
    }
    return (url: '$base$master', seconds: seconds);
  }

  /// Total duration of an HLS playlist (following one level of master ->
  /// variant), used to label sources with their length. Null on failure.
  Future<int?> _playlistDurationSeconds(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      var text = await _api.getText(url, headers: headers);
      if (text.contains('#EXT-X-STREAM-INF')) {
        final base = Uri.parse(url);
        String? variant;
        for (final line in text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
          variant = base.resolve(trimmed).toString();
          break;
        }
        if (variant != null) {
          text = await _api.getText(variant, headers: headers);
        }
      }
      final seconds = _playlistSeconds(text);
      return seconds > 0 ? seconds : null;
    } catch (_) {
      return null;
    }
  }

  static String _fmtDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:$ss'
        : '$minutes:$ss';
  }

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

  /// Resolves one provider source to a playable stream. Called by the
  /// player when a highlight source is opened/switched inside the player
  /// (same flow as match streams), not ahead of time.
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
      if (selected.provider == HighlightProvider.hoofoot) {
        final resolved = await _resolveHoofoot(selected.sourceUrl);
        url = resolved?.url ?? '';
        durationSeconds = resolved?.seconds;
        // DailyVid serves segments only to hoofoot.net referers.
        headers = _hoofootHeaders();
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
      // Some resolved URLs have no .m3u8 extension (e.g. OK.ru's /video/
      // endpoints); Media3 then mis-sniffs the source and fails instantly
      // even though every hop 200s. Route those through the local relay,
      // which serves a stable .m3u8 URL (same as DamiTV playback).
      var playUrl = url;
      var playHeaders = headers;
      final urlPath = Uri.tryParse(url)?.path ?? url;
      if (!urlPath.endsWith('.m3u8') && !url.contains('127.0.0.1')) {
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

  Future<String?> _resolveEmbed(String embed) async {
    final uri = Uri.tryParse(embed);
    if (uri == null) return null;
    if (uri.host.contains('ok.ru')) return _resolveOkRu(embed);
    if (uri.host.contains('morencius') ||
        uri.host.contains('vidhide') ||
        uri.host.contains('voe')) {
      return _unpackPacker(await _api.getText(embed, headers: _htmlHeaders));
    }
    return null;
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

  /// Unpacks the `eval(function(p,a,c,k,e,d){...})` packer used by VidHide
  /// players and returns the first master playlist URL.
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
      // Prefer WordPress's pre-resized renditions: the full original is
      // megabytes for a ~550px tile slot (slow decode + disk cache bloat
      // on TV hardware).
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

class _HoofootMatch {
  const _HoofootMatch({
    required this.home,
    required this.away,
    this.league,
    this.logo,
    this.date,
  });

  final String home;
  final String away;
  final String? league;
  final String? logo;
  final String? date;
}
