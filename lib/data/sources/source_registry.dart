import 'event_source.dart';

class SourceDescriptor {
  const SourceDescriptor({
    required this.id,
    required this.displayName,
    required this.description,
    required this.role,
    this.enabledByDefault = false,
    this.docsUrl,
  });

  final String id;
  final String displayName;
  final String description;
  final SourceRole role;
  final bool enabledByDefault;
  final String? docsUrl;
}

/// A single catalogue used by Settings → Sources and by the repositories.
abstract final class SourceRegistry {
  static const eventSources = <SourceDescriptor>[
    SourceDescriptor(
      id: 'dudetv',
      displayName: 'DUDE TV (priority)',
      description: 'Refreshed JSON feed of live events with multiple sources.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/STCREATIVE12/Sportzx-dudeapi',
    ),
    SourceDescriptor(
      id: 'thesportsdb',
      displayName: 'TheSportsDB',
      description: 'Free fixtures, scores and crests. Metadata only.',
      role: SourceRole.metadata,
      enabledByDefault: true,
      docsUrl: 'https://www.thesportsdb.com/free_sports_api',
    ),
    SourceDescriptor(
      id: 'sportzx',
      displayName: 'SportzX',
      description: 'Encrypted gateway feed; SXR/AES decoded in-app.',
      role: SourceRole.streams,
      docsUrl: 'https://github.com/rajhodedara/live-sport-plugin',
    ),
    SourceDescriptor(
      id: 'ak47',
      displayName: 'AK47 Live',
      description: 'Encrypted events feed plus public M3U mirrors.',
      role: SourceRole.streams,
      docsUrl: 'https://fawasp.pages.dev/playlist.txt',
    ),
    SourceDescriptor(
      id: 'cricify',
      displayName: 'Cricify (Sportify)',
      description: 'Firebase-discovered catalogue; AES decrypted in-app.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'livxow',
      displayName: 'LivXow',
      description: 'Substitution + AES encrypted events and channels.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'playfy',
      displayName: 'PlayFy',
      description: 'FNV-derived AES key/IV catalogue.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'playztv',
      displayName: 'PlayZ TV',
      description: 'Byte-swapped AES catalogue with proxy failover.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'sktech',
      displayName: 'SKTech TV',
      description: 'Four-pass AES decryption with Firebase discovery.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'sportzx2',
      displayName: 'SportzX (API)',
      description: 'Second SportzX toggle: Firebase + SXR v3 + legacy keys.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://github.com/harsh-found/sportify-api',
    ),
    SourceDescriptor(
      id: 'crexify',
      displayName: 'CrexiFy TV',
      description: 'Four-variant AES catalogue recovered from the v4.5 APK.',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://crexifytv.pro/',
    ),
    SourceDescriptor(
      id: 'geesports',
      displayName: 'GeeSports',
      description: 'Native cert-derived AES catalogue (v3.9 APK).',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://www.geesports.xyz/',
    ),
    SourceDescriptor(
      id: 'aksports',
      displayName: 'AK47 Sports',
      description: 'AK47Sports native/Java cascade catalogue (Firebase RC).',
      role: SourceRole.streams,
      enabledByDefault: true,
      docsUrl: 'https://www.ak47sports.pro/',
    ),
  ];

  /// No bundled playlist sources: custom M3Us are added in Settings.
  static const playlistSources = <SourceDescriptor>[];

  static const all = <SourceDescriptor>[...eventSources, ...playlistSources];

  static SourceDescriptor? find(String id) {
    for (final source in all) {
      if (source.id == id) return source;
    }
    return null;
  }
}
