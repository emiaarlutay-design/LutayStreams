/// Application-wide constants. Keep branding and behaviour knobs here.
abstract final class AppConstants {
  static const String appName = 'LutayStreams';
  static const String tagline = 'Every game. One calm place.';
  static const String version = '0.1.0';

  /// The app never displays ads. This is a product decision, not a setting.
  static const bool adsEnabled = false;

  static const Duration feedRefreshInterval = Duration(minutes: 5);
  static const Duration epgRefreshInterval = Duration(hours: 6);
  static const Duration httpTimeout = Duration(seconds: 30);

  /// Slow networks (and some feed CDNs) need a second, longer attempt. Used
  /// once for transport timeouts; HTTP errors fail immediately.
  static const Duration retryHttpTimeout = Duration(seconds: 45);

  /// Free sports-data test key. The old key `3` was permanently disabled.
  static const String theSportsDbKey = '123';

  static const List<String> monochromeAccents = <String>[
    'Pure White',
    'Soft Silver',
    'Warm Grey',
  ];
}
