import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum TargetFormFactor { tv, mobile, tablet, desktop }

/// Central place for platform identity.
///
/// * Android TV is detected heuristically (large screen on Android); users can
///   force the TV layout in Settings.
/// * Tizen is built with `flutter-tizen` (Samsung fork, Tizen 6.0+).
/// * tvOS is built with the community `flutter-tvos` CLI. It reports
///   `Platform.operatingSystem == 'tvos'` and has no WebKit, so embed-style
///   sources are filtered out there.
abstract final class PlatformDetector {
  static bool get isTvOs => Platform.operatingSystem == 'tvos';
  static bool get isTizen => Platform.operatingSystem == 'tizen';
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;
  // tvOS reports Platform.isIOS == true too — exclude it here.
  static bool get isIos => !kIsWeb && Platform.isIOS && !isTvOs;
  static bool get isWeb => kIsWeb;

  /// WebKit is unavailable on tvOS; WebView-based embed sources cannot play.
  static bool get supportsWebView => !isTvOs && !isTizen;

  /// ClearKey DASH via better_player_enhanced is Android-only (Media3).
  static bool get supportsClearKeyDash => isAndroid;

  static String get platformName {
    if (isTvOs) return 'tvOS';
    if (isTizen) return 'Tizen OS';
    if (isAndroid) return 'Android';
    if (isIos) return 'iOS';
    if (isWeb) return 'Web';
    return defaultTargetPlatform.name;
  }

  static TargetFormFactor formFactor(
    BuildContext context, {
    bool forceTvLayout = false,
  }) {
    if (forceTvLayout || isTvOs || isTizen) return TargetFormFactor.tv;

    final shortestSide = MediaQuery.sizeOf(context).shortestSide;
    if (isAndroid && shortestSide >= 480) return TargetFormFactor.tv;
    if (shortestSide >= 900) return TargetFormFactor.desktop;
    if (shortestSide >= 600) return TargetFormFactor.tablet;
    return TargetFormFactor.mobile;
  }

  static bool isTv(BuildContext context, {bool forceTvLayout = false}) =>
      formFactor(context, forceTvLayout: forceTvLayout) == TargetFormFactor.tv;
}
