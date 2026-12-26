import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../domain/services/resolvers/webview_embed_resolver.dart';

/// Off-stage WebView used only to observe dynamically generated embed pages.
class WebViewProbeHost extends StatefulWidget {
  const WebViewProbeHost({super.key});

  @override
  State<WebViewProbeHost> createState() => _WebViewProbeHostState();
}

class _WebViewProbeHostState extends State<WebViewProbeHost> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => WebViewEmbedProbe.instance.markReady(),
          onWebResourceError: (error) => WebViewEmbedProbe.instance.markFailed(
            error.description,
            mainFrame: error.isForMainFrame ?? true,
          ),
        ),
      )
      ..addJavaScriptChannel(
        WebViewEmbedProbe.fetchChannelName,
        onMessageReceived: (message) =>
            WebViewEmbedProbe.instance.onFetchMessage(message.message),
      );
    WebViewEmbedProbe.instance.attach(_controller);
  }

  @override
  void dispose() {
    WebViewEmbedProbe.instance.detach(_controller);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 1,
    height: 1,
    child: WebViewWidget(controller: _controller),
  );
}
