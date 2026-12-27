import 'dart:convert';

import '../../core/crypto/app_codecs.dart';
import '../../core/crypto/sportify_crypto.dart';
import 'sportify_source.dart';

/// Provider definitions ported from `harsh-found/sportify-api`.
/// Each has its own Firebase config, decryption pipeline and stream path shape.
final class SportifySpecs {
  SportifySpecs._();

  static const String _dalvik = 'Dalvik/2.1.0 (Linux; U; Android 10; SM-A505F)';
  static const String _dalvikShort =
      'Dalvik/2.1.0 (Linux; U; Android 13; Pixel 7 Pro Build/TQ3A.230901.001)';
  static const String _okHttp = 'okhttp/4.9.2';

  static final List<SportifySpec> all = <SportifySpec>[
    SportifySpec(
      id: 'cricify',
      displayName: 'Cricify (Sportify)',
      description:
          'Firebase-configured Cricify catalogue with AES decrypted feeds.',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://cftkhffmgf147.top',
      userAgent: _okHttp,
      eventPath: 'categories/live-events.txt',
      scheme: 'cricify://',
      decrypt: SportifyCrypto.cricifyDecrypt,
      pathResolver: (id) {
        var slug = id
            .replaceFirst('cricify://', '')
            .replaceFirst('cric:', '')
            .replaceFirst('cric_', '')
            .replaceFirst(RegExp(r'^ch_'), '');
        if (slug.startsWith('live_')) return null;
        if (slug.isEmpty) return null;
        return 'channels/${slug.toLowerCase()}.txt';
      },
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '963020218535/namespaces/firebase:fetch?key='
          'AIzaSyAh9jkEU0E_UYxH0m_BKAt-uUSTiTPqhb8',
      appId: '1:963020218535:android:47ec53252c64fb3c9c7b82',
      instanceId: 'app_node',
      configKeys: const <String>['cric_api1'],
      fallbackPlaylists: const <String>[
        'https://raw.githubusercontent.com/srhady/willow-event/refs/heads/main/primevideo_sports.m3u',
        'https://raw.githubusercontent.com/doctor-8trange/zyphx8/refs/heads/main/data/fancode.m3u',
        'https://raw.githubusercontent.com/doctor-8trange/zyphora/refs/heads/main/data/sony.m3u',
        'https://baila-lentoo.pages.dev/tnttt/playlist.m3u',
      ],
    ),
    SportifySpec(
      id: 'livxow',
      displayName: 'LivXow',
      description: 'Native-template AES catalogue (v2.5 app); substitution codec fallback.',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://sueugeuisjetegejeid.shop',
      fallbackBases: const <String>[
        'https://hshshebegge.store',
        'https://sohsjodhegsiejeh.shop',
      ],
      userAgent: _okHttp,
      eventPath: 'events.txt',
      scheme: 'livxow://',
      decrypt: AppCodecs.livXowDecrypt,
      pathResolver: (id) => _pathLike(
        id.replaceFirst('livxow://', '').replaceFirst('livxow:', ''),
      ),
      wrapperKey: 'event',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '459539398637/namespaces/firebase:fetch?key='
          'AIzaSyBIfjXqlm2QLLctnTUQUNK9j9Kf2ybS7yw',
      appId: '1:459539398637:android:96270124df48971af131e4',
      instanceId: 'livxow_node',
      configKeys: const <String>['api_url'],
      fallbackPlaylists: const <String>[
        'https://raw.githubusercontent.com/srhady/willow-event/refs/heads/main/live_sports.m3u',
      ],
    ),
    SportifySpec(
      id: 'playfy',
      displayName: 'PlayFy',
      description:
          'DEADBEEF-container + FNV-derived AES catalogue (WWE, cricket, UFC).',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://easypdfmaker.online',
      fallbackBases: const <String>[
        'https://fotmoin.online',
        'https://reliablewebcenter.online',
      ],
      userAgent: 'PLAYFy/1.7 (Android)',
      eventPath: 'cats/live-events.json',
      scheme: 'playfy://',
      decrypt: SportifyCrypto.playFyDecrypt,
      pathResolver: (id) {
        final clean = id
            .replaceFirst('playfy://', '')
            .replaceFirst('playfy:', '');
        if (clean.endsWith('.json') || clean.contains('/')) return clean;
        final digits = RegExp(r'\d+').firstMatch(clean)?.group(0);
        return 'channels/${digits ?? clean}.json';
      },
      envelopeKey: 'data',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '239487160038/namespaces/firebase:fetch?key='
          'AIzaSyDdHIwVAD3XgP5bEwZOcR1QIz7gO5q5EoM',
      appId: '1:239487160038:android:308875071ce6f0fd48f527',
      instanceId: 'playfy_node',
      configKeys: const <String>['baseUrl'],
    ),
    SportifySpec(
      id: 'playztv',
      displayName: 'PlayZ TV',
      description:
          'Three-variant AES cascade (Px / substitution / plain) catalogue.',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://adsaddaa.shop',
      fallbackBases: const <String>[
        'https://new-heylookme.shop',
        'https://heylookme.shop',
        'https://image28228.shop',
      ],
      userAgent: _dalvik,
      eventPath: 'events.txt',
      scheme: 'playztv://',
      decrypt: AppCodecs.playzDecrypt,
      pathResolver: (id) => _pathLike(
        id.replaceFirst('playztv://', '').replaceFirst('playztv_', ''),
        tryDecode: true,
      ),
      wrapperKey: 'event',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '516859456626/namespaces/firebase:fetch?key='
          'AIzaSyDKRqLlbaZBIpHzLBiQTUrJqr3gN-nDWWc',
      appId: '1:516859456626:android:12a75869902c4f8a6826eb',
      instanceId: 'playztv_node',
      configKeys: const <String>['api_url'],
      fallbackPlaylists: const <String>[
        'https://raw.githubusercontent.com/srhady/willow-event/refs/heads/main/live_sports.m3u',
      ],
    ),
    SportifySpec(
      id: 'sktech',
      displayName: 'SKTech TV',
      description: 'Four-pass AES decryption with Firebase endpoint discovery.',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://kk001-a17.pages.dev',
      fallbackBases: const <String>[
        'https://welalagaa.site',
        'https://matkeritnagurorxbxb.store',
        'https://us.bandspx.com',
      ],
      userAgent: _okHttp,
      eventPath: 'events.txt',
      scheme: 'sktech://',
      decrypt: AppCodecs.sktechAppDecrypt,
      pathResolver: (id) {
        final clean = id
            .replaceFirst('sktech://', '')
            .replaceFirst('sktech:', '')
            .replaceFirst('sktech_', '');
        if (clean.startsWith('http')) return clean;
        return _pathLike(clean.replaceAll('_', '/'));
      },
      wrapperKey: 'event',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '330162934410/namespaces/firebase:fetch?key='
          'AIzaSyClGjK1EBL-ZLbCoep1z5QSmwMyHshimSk',
      appId: '1:330162934410:android:0d81c4732e3d206d6cd373',
      instanceId: 'sktech_node',
      configKeys: const <String>['api_url'],
    ),
    SportifySpec(
      id: 'sportzx2',
      displayName: 'SportzX (API)',
      description: 'Second SportzX variant: Firebase discovery, SXR v3 + legacy AES keys.',
      docsUrl: 'https://github.com/harsh-found/sportify-api',
      defaultBase: 'https://in.dotmatrixstream.us',
      fallbackBases: const <String>['https://android.onlystream.stream'],
      userAgent: _dalvikShort,
      eventPath: 'events.json',
      scheme: 'sportzx://',
      decrypt: SportifyCrypto.sportzX2Decrypt,
      pathResolver: (id) {
        final clean = id
            .replaceFirst('sportzx2:', '')
            .replaceFirst('sportzx://', '')
            .replaceFirst('sportzx_', '')
            .replaceFirst(RegExp(r'^ch_'), '');
        return RegExp(r'^\d+$').hasMatch(clean) ? clean : null;
      },
      envelopeKey: 'data',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '234785582029/namespaces/firebase:fetch?key='
          'AIzaSyCTIFo_vw_-XrjzDeE1yG4KuAqGLchzZ0M',
      appId: '1:234785582029:android:f5f9299eaa7a0d73c93284',
      instanceId: 'sportzx_node',
      configKeys: const <String>['api_url'],
      mirrorConfigKeys: const <String>['api_url_tv'],
      fallbackPlaylists: const <String>[
        'https://baila-lentoo.pages.dev/tnttt/playlist.m3u',
        'https://raw.githubusercontent.com/abusaeeidx/IPTV-Scraper-Zilla/refs/heads/main/SOFAST.m3u',
      ],
    ),
    // Providers recovered directly from their APKs (`App Aks/api_recovery`).
    // Same template family as the AK47/Sportify event feeds: events.txt
    // items are {"event": "<json>"} wrappers whose `links` points at a
    // pro/*.txt detail file with the playable stream list.
    SportifySpec(
      id: 'crexify',
      displayName: 'CrexiFy TV',
      description: 'Four-variant AES-CBC cascade catalogue (com.crexify.tv).',
      docsUrl: 'https://crexifytv.pro/',
      defaultBase: 'https://newbdssm.site',
      fallbackBases: const <String>[
        'https://hellonop.pages.dev',
        'https://crexifytv.pro',
      ],
      userAgent: _okHttp,
      eventPath: 'events.txt',
      scheme: 'crexify://',
      decrypt: AppCodecs.crexifyDecrypt,
      pathResolver: (id) => _pathLike(id.replaceFirst('crexify://', '')),
      wrapperKey: 'event',
    ),
    SportifySpec(
      id: 'geesports',
      displayName: 'GeeSports',
      description: 'Native cert-derived AES catalogue (com.live.geesports).',
      docsUrl: 'https://www.geesports.xyz/',
      defaultBase: 'https://luckdbsmsssm.site',
      fallbackBases: const <String>['https://mkvcinemas.co'],
      userAgent: _okHttp,
      eventPath: 'events.txt',
      scheme: 'geesports://',
      decrypt: AppCodecs.geesportsDecrypt,
      pathResolver: (id) => _pathLike(id.replaceFirst('geesports://', '')),
      wrapperKey: 'event',
    ),
    SportifySpec(
      id: 'aksports',
      displayName: 'AK47 Sports',
      description:
          'AK47Sports v1.6 native/Java cascade catalogue (Firebase RC host).',
      docsUrl: 'https://www.ak47sports.pro/',
      defaultBase: 'https://hellobansnsnbu1.xyz',
      fallbackBases: const <String>['https://zerohazaarop.store'],
      userAgent: _okHttp,
      eventPath: 'events.txt',
      scheme: 'aksports://',
      decrypt: AppCodecs.aksportsDecrypt,
      pathResolver: (id) => _pathLike(id.replaceFirst('aksports://', '')),
      wrapperKey: 'event',
      firebaseUrl:
          'https://firebaseremoteconfig.googleapis.com/v1/projects/'
          '987682933046/namespaces/firebase:fetch?key='
          'AIzaSyCOhPo6X5o8517oC_tFtH_L8ka3ElacTu0',
      appId: '1:987682933046:android:b0d2f52255416b34cb0b97',
      instanceId: 'aksports_node',
      configKeys: const <String>['api_url'],
    ),
  ];

  static SportifySpec? byId(String id) {
    for (final spec in all) {
      if (spec.id == id) return spec;
    }
    return null;
  }

  static String? _pathLike(String raw, {bool tryDecode = false}) {
    var path = raw;
    try {
      path = Uri.decodeComponent(path);
    } catch (_) {}
    if (tryDecode && !_looksLikePath(path)) {
      try {
        final bytes = base64Url.decode(
          path.padRight((path.length + 3) ~/ 4 * 4, '='),
        );
        final decoded = utf8.decode(bytes);
        if (_looksLikePath(decoded)) return decoded;
      } catch (_) {}
    }
    return _looksLikePath(path) ? path : null;
  }

  static bool _looksLikePath(String path) =>
      path.contains('pro/') ||
      path.contains('channels/') ||
      path.endsWith('.txt') ||
      path.endsWith('.json');
}
