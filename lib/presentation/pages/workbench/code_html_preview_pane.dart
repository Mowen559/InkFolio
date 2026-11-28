import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// HTML / CSS / JS 真实 WebView 实时预览与控制台捕获面板
class CodeHtmlPreviewPane extends StatefulWidget {
  final String htmlContent;
  final int runRevision;
  final void Function(String level, String message) onConsoleLog;

  const CodeHtmlPreviewPane({
    super.key,
    required this.htmlContent,
    required this.runRevision,
    required this.onConsoleLog,
  });

  @override
  State<CodeHtmlPreviewPane> createState() => _CodeHtmlPreviewPaneState();
}

class _CodeHtmlPreviewPaneState extends State<CodeHtmlPreviewPane> {
  InAppWebViewController? _controller;

  @override
  void didUpdateWidget(covariant CodeHtmlPreviewPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runRevision != widget.runRevision && _controller != null) {
      _controller!.loadData(
        data: widget.htmlContent,
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: WebUri('about:blank'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (InAppWebViewPlatform.instance == null) {
      return Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF0D111C),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withOpacity(0.1)),
        ),
        child: Text(
          'WebView 渲染预览需在桌面或移动设备运行环境激活（当前为无头测试模式）。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: theme.hintColor),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: InAppWebView(
        initialData: InAppWebViewInitialData(
          data: widget.htmlContent,
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: WebUri('about:blank'),
        ),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          isInspectable: kDebugMode,
          transparentBackground: false,
        ),
        onWebViewCreated: (c) => _controller = c,
        onConsoleMessage: (_, msg) {
          widget.onConsoleLog(msg.messageLevel.toString(), msg.message);
        },
      ),
    );
  }
}
