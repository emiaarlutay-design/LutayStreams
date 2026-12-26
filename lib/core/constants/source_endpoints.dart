import 'app_constants.dart';

/// Every endpoint gathered during research, in one auditable place.
///
/// Sources are grouped by *role*, not by trust. Enabling a source is a user
/// decision made in Settings → Sources. See docs/SOURCES.md for the full
/// research notes, including legal status and known outages.
abstract final class SourceEndpoints {
  // ---------------------------------------------------------------------------

  // Stream / event aggregators (JSON)
  // ---------------------------------------------------------------------------

  /// DUDE TV decrypted feed, republished by the STCREATIVE12/Sportzx-dudeapi
  /// fork after mdjamsad9/dudetvapi was taken down. Served via raw GitHub
  /// (the fork's GitHub Pages site is not enabled).
  static const String dudeTvBase =
      'https://raw.githubusercontent.com/STCREATIVE12/Sportzx-dudeapi/'
      'main/public_decrypted/';
  static const String dudeTvEvents = '${dudeTvBase}events.json';
  static const String dudeTvEventsWithChannels =
      '${dudeTvBase}events_with_channels.json';
  static String dudeTvChannel(int id) => '${dudeTvBase}channels/$id.json';

  /// Last-resort relay for networks that block the host at the TLS layer.
  static const String readerRelay = 'https://r.jina.ai/http://';
  static String relayFor(String url) =>
      '$readerRelay${url.replaceFirst(RegExp(r'^https?://'), '')}';

  /// SportzX gateways serving encrypted events.json / channels/*.json.
  /// `us.bandspx.com` is the live Remote Config base (V4 payloads).
  static const List<String> sportzXGateways = <String>[
    'https://us.bandspx.com/',
    'https://in.dotmatrixstream.us/',
    'https://android.onlystream.stream/',
    'https://cdn-stream.top/',
  ];

  /// Upstream's refreshed plaintext catalogue, used when their gateway
  /// rotates the payload cipher (as it did with v4 in Nov 2026).
  static const String sportzXSeed =
      'https://raw.githubusercontent.com/rajhodedara/live-sport-plugin/'
      'main/src/data/sportzx_events.json';
  static const String sportzXSeedAsset = 'assets/data/sportzx_events.json';

  /// AK47 — encrypted events feed and plain M3U mirrors.
  static const String ak47Events = 'https://hellobabu.xyz/events.txt';
  static const String ak47Base = 'https://hellobabu.xyz';
  static const List<String> ak47Playlists = <String>[
    'https://fawasp.pages.dev/playlist.txt',
    'https://axsp.pages.dev/playlist.txt',
  ];

  /// DamiTV moved to OnDemand: https://ondemand.st/api-docs.
  /// Old damitv.* domains redirect here, so use the canonical host directly.
  static const String damiTvApi = 'https://ondemand.st/papi/api/streams';
  static const String damiTvMatches = 'https://ondemand.st/papi/matches/all';
  static const String damiTvExtract = 'https://ondemand.st/papi/extract-url/';
  static const String damiTvCdn = 'https://messi.damitv.st';
  static const String damiTvReferer = 'https://ondemand.st/';
  static const String damiTvToken = 'https://ondemand.st/papi/hls-token';

  // ---------------------------------------------------------------------------
  // Metadata / schedules (no streams)
  // ---------------------------------------------------------------------------
  static const String theSportsDbBase =
      'https://www.thesportsdb.com/api/v1/json/${AppConstants.theSportsDbKey}';
  static String theSportsDbByDay(String yyyyMmDd, String sport) =>
      '$theSportsDbBase/eventsday.php?d=$yyyyMmDd&s=$sport';
  static String theSportsDbNext(String leagueId) =>
      '$theSportsDbBase/eventsnextleague.php?id=$leagueId';
  static String theSportsDbLeague(String leagueId) =>
      '$theSportsDbBase/lookuptable.php?l=$leagueId';

  /// SportEventz publishes per-day broadcast schedules (HTML, not JSON).
  static const String sportEventzBase = 'https://www.sporteventz.com/en';
  static String sportEventzDay(DateTime day) {
    final d =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')} 00:00:00';
    return '$sportEventzBase/component/magictable/?Itemid=0&se_date=$d'
        '&se_module=bW9kX3Nwb3J0ZXZlbnRzX2ZpbHRlcg==&se_id=U2NoZWR1bGU=';
  }

  /// livesoccertv-parser (pablopunk) — reference algorithm for broadcast
  /// matching. The service itself has no documented public JSON API; kept for
  /// algorithm parity, not as a runtime dependency.
  static const String liveSoccerTvHelp =
      'http://api.livesoccertv.com/help.php?lang=en';

  /// Requires the user's own key. Optional enrichment only.
  static const String serpApiGoogleSports =
      'https://serpapi.com/search?engine=google_sports';

  /// Requires the user's own key.
  static const String apiFootball = 'https://apiv2.allsportsapi.com/football/';

  // ---------------------------------------------------------------------------
  // Public M3U playlists
  // ---------------------------------------------------------------------------
  /// rebeliptv is a self-hosted server; the app accepts a user-supplied URL.
  static const String rebeliptvDocs = 'https://www.rebeliptv.com';

  /// Reference projects (not runtime dependencies).
  static const references = <String, String>{
    'vysetv': 'https://gitlab.com/ayman707-ux/vysetv',
    'footyLive': 'https://github.com/OgBek/footyLive',
    'live-sport-plugin': 'https://github.com/rajhodedara/live-sport-plugin',
    'NuvioPlusIPTV': 'https://github.com/homelessbrian/NuvioPlusIPTV',
    'SportioTV': 'https://github.com/trenntl/SportioTV',
    'Nuvio-ReSeq': 'https://github.com/abbaskip/Nuvio-ReSeq',
    'livesoccertv-parser': 'https://github.com/pablopunk/livesoccertv-parser',
    'all-sports-api': 'https://github.com/api-evangelist/all-sports-api',
    'sportsflix': 'https://github.com/rtfpessoa/sportsflix',
    'xstream': 'https://github.com/SanuSanal/xstream',
    'SimplStream': 'https://github.com/JustANormalChurro/SimplStream',
    'rebeliptv': 'https://github.com/rebeliptv/iptv',
  };
}
