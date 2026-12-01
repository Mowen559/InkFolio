import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/primitives/headless_media_primitives.dart';
import '../../core/kernel/primitives/mohai_bridge_host.dart';

/// 受控 WebSurface 长尾查看器宿主容器（支持零宿主发版运行 PDF/富文档小程序）
class WebSurfaceViewerPage extends StatefulWidget {
  final ContributedViewerDescriptor viewer;
  final ViewerOpenContext openContext;
  final DocumentStreamReader? streamReader;

  const WebSurfaceViewerPage({
    super.key,
    required this.viewer,
    required this.openContext,
    this.streamReader,
  });

  @override
  State<WebSurfaceViewerPage> createState() => _WebSurfaceViewerPageState();
}

class _WebSurfaceViewerPageState extends State<WebSurfaceViewerPage> {
  late final MohaiBridgeHost _bridgeHost;
  final Map<String, Map<String, dynamic>> _sessionProgress = {};

  @override
  void initState() {
    super.initState();
    final reader = widget.streamReader ??
        IoDocumentStreamReader(uri: widget.openContext.uri, headers: widget.openContext.headers);
    _bridgeHost = MohaiBridgeHost(
      sessionId: 'ws_${DateTime.now().microsecondsSinceEpoch}',
      context: widget.openContext,
      streamReader: reader,
      readThemeTokens: () {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final primary = Theme.of(context).colorScheme.primary;
        return {
          'mode': isDark ? 'dark' : 'light',
          '--primary': '#${primary.value.toRadixString(16).padLeft(8, '0').substring(2)}',
        };
      },
      loadProgress: (uri) async => _sessionProgress[uri],
      saveProgress: (uri, p) async => _sessionProgress[uri] = p,
      onToast: (msg) {
        if (!mounted || msg.isEmpty) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      },
      onClose: () {
        if (mounted) Navigator.of(context).maybePop();
      },
    );
  }

  @override
  void dispose() {
    _bridgeHost.dispose();
    super.dispose();
  }

  String _bootstrapScript() => '''
window.MohaiBridge = {
  sessionId: ${jsonEncode(_bridgeHost.sessionId)},
  invoke: function(method, params) {
    return window.flutter_inappwebview.callHandler('mohaiBridge', {
      sessionId: ${jsonEncode(_bridgeHost.sessionId)},
      method: method,
      params: params || {}
    });
  }
};
''';

  @override
  Widget build(BuildContext context) {
    final html = widget.viewer.entryHtml?.trim() ?? '';
    final url = widget.viewer.entryUrl?.trim() ?? '';

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.openContext.title.isNotEmpty ? widget.openContext.title : widget.viewer.title),
      ),
      body: InAppWebView(
        initialData: html.isNotEmpty ? InAppWebViewInitialData(data: html) : null,
        initialUrlRequest: html.isEmpty && url.isNotEmpty ? URLRequest(url: WebUri(url)) : null,
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          allowFileAccessFromFileURLs: false,
          allowUniversalAccessFromFileURLs: false,
        ),
        onWebViewCreated: (controller) {
          controller.addJavaScriptHandler(
            handlerName: 'mohaiBridge',
            callback: (args) async {
              final raw = args.isNotEmpty && args.first is Map ? Map<String, dynamic>.from(args.first as Map) : const <String, dynamic>{};
              return await _bridgeHost.handleMessage(raw);
            },
          );
        },
        onLoadStop: (controller, _) async {
          await controller.evaluateJavascript(source: _bootstrapScript());
        },
      ),
    );
  }
}
