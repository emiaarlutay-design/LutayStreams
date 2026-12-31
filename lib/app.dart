import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_constants.dart';
import 'core/platform/platform_detector.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'shared/widgets/webview_probe_host.dart';

class LutayStreamsApp extends ConsumerWidget {
  const LutayStreamsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return Shortcuts(
      // Android TV's DPAD_CENTER arrives as `select`, not `enter`.
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      child: MaterialApp.router(
        title: AppConstants.appName,
        debugShowCheckedModeBanner: false,
        // Always Obsidian (dark) at the default 1.00x text scale.
        theme: AppTheme.dark,
        themeMode: ThemeMode.dark,
        routerConfig: router,
        builder: (context, child) {
          return Stack(
            children: [
              child ?? const SizedBox.shrink(),
              // tvOS has no WebKit; Tizen and Windows have no WebView plugin.
              if (PlatformDetector.supportsWebView)
                const Positioned(
                  left: -10000,
                  top: -10000,
                  width: 1,
                  height: 1,
                  child: ExcludeFocus(
                    excluding: true,
                    child: WebViewProbeHost(),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
