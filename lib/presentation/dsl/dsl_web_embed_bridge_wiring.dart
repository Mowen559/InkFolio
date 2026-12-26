import 'dart:collection';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/browser/headless_media_sniffer.dart';
import '../components/webview/embedded_webview_bridge.dart';
import '../components/webview/embedded_webview_config.dart';
import '../components/webview/embedded_webview_content_resolver.dart';
import '../components/webview/embedded_webview_sniff_hook.dart';
import '../components/webview/hiker_x5_bridge_script.dart';

/// DslWebEmbed 统一底层桥接与 JS 流媒体嗅探接线器（与 HikerEmbeddedWebview 共用能力）
class DslWebEmbedBridgeWiring {
  DslWebEmbedBridgeWiring._();

  static UnmodifiableListView<UserScript> buildUserScripts(String initialUrl) {
    final base = HikerX5BridgeScript.buildInitialUserScripts(rawUrl: initialUrl);
    return UnmodifiableListView<UserScript>([
      ...base,
      UserScript(
        source: EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ]);
  }

  static InAppWebViewSettings buildSettings({
    required EmbeddedWebviewConfig cfg,
    required bool allowNewTabs,
  }) {
    return InAppWebViewSettings(
      userAgent: cfg.resolveEffectiveUa(isDesktopUa: cfg.defaultDesktopUa),
      javaScriptEnabled: true,
      supportMultipleWindows: allowNewTabs,
      javaScriptCanOpenWindowsAutomatically: false,
      allowsInlineMediaPlayback: true,
      mediaPlaybackRequiresUserGesture: false,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      useShouldInterceptRequest: !Platform.isWindows,
      contentBlockers: cfg.buildContentBlockers(),
    );
  }

  static void registerAllHandlers({
    required InAppWebViewController controller,
    required EmbeddedWebviewBridge bridge,
    required dynamic Function() contextProvider,
    required bool Function() isMounted,
    required String Function() currentUrlProvider,
    required void Function(String url, String mediaType, Map<String, String> headers) onMediaDetected,
    required void Function(String url) onOpenMedia,
    required Future<void> Function(String nextUrl) onLoadNextUrl,
  }) {
    bridge.registerHandlers(
      controller,
      contextProvider: contextProvider as dynamic,
      isMounted: isMounted,
      onSniffedMedia: (u) => onMediaDetected(u, _inferMediaType(u), const {}),
      onOpenMedia: onOpenMedia,
      onRefreshWebView: onLoadNextUrl,
      onEvalPrivateJs: (code) => EmbeddedWebviewContentResolver.evaluateFbaLazyRule(
        code,
        currentUrl: currentUrlProvider(),
      ),
    );
    EmbeddedWebviewContentResolver.registerX5ExtraHandlers(
      controller,
      contextProvider: contextProvider as dynamic,
      isMounted: isMounted,
      currentUrl: currentUrlProvider(),
      currentUrlProvider: currentUrlProvider,
    );
    EmbeddedWebviewContentResolver.registerUnifiedMediaSniffHandler(
      controller,
      onDetected: onMediaDetected,
    );
  }

  static bool isBlankPage(String url) {
    final trimmed = url.trim().toLowerCase();
    return trimmed.isEmpty || trimmed == 'about:blank';
  }

  static Map<String, String> mediaHeadersForPage(String pageUrl) {
    final trimmed = pageUrl.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return {'Referer': trimmed};
    }
    return const {};
  }

  static Future<void> injectRuntimeScripts({
    required InAppWebViewController controller,
    required String currentUrl,
    required bool muted,
  }) async {
    if (isBlankPage(currentUrl)) return;
    try {
      await controller.evaluateJavascript(
        source: HikerX5BridgeScript.buildBridgeEnvironmentScript(currentUrl),
      );
      await controller.evaluateJavascript(
        source: EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs,
      );
      await EmbeddedWebviewBridge.injectInto(controller);
      if (muted) {
        await controller.evaluateJavascript(
          source: EmbeddedWebviewSniffHook.buildSetTabMutedJs(true, pauseInactive: false),
        );
      }
    } catch (_) {}
  }

  static void checkAndReportUrlIfMedia(
    String url,
    void Function(String url, String mediaType, Map<String, String> headers) onDetected, {
    String pageUrl = '',
  }) {
    final best = HeadlessMediaSniffer.pickBestMediaStream([url]);
    if (best != null) {
      onDetected(best, _inferMediaType(best), mediaHeadersForPage(pageUrl));
    }
  }

  static String _inferMediaType(String url) {
    final lower = url.toLowerCase();
    if (RegExp(r'\.(?:mp3|ogg|m4a|aac|flac)(?:$|[?#&])').hasMatch(lower)) return 'audio';
    return 'video';
  }

  static Widget buildMessageBox(
    ThemeData theme, {
    required IconData icon,
    required String message,
    required double minHeight,
  }) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: theme.hintColor),
          const SizedBox(height: 8),
          Text(message, style: TextStyle(fontSize: 13, color: theme.hintColor)),
        ],
      ),
    );
  }

  static Widget buildErrorBanner({
    required ThemeData theme,
    required String errorMsg,
    required VoidCallback onReload,
    required VoidCallback onToggleUa,
    required VoidCallback onClearSiteData,
  }) {
    return Positioned(
      left: 12,
      right: 12,
      bottom: 12,
      child: Material(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  errorMsg,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer),
                ),
              ),
              TextButton(onPressed: onReload, child: const Text('重试')),
              TextButton(onPressed: onToggleUa, child: const Text('切UA')),
              TextButton(onPressed: onClearSiteData, child: const Text('清理重试')),
            ],
          ),
        ),
      ),
    );
  }
}
