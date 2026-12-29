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

  /// 轻量嗅探脚本集（仅注入 JS 流媒体 Hook，不加载重型 X5 桥接脚本）
  static UnmodifiableListView<UserScript> buildSniffOnlyUserScripts() =>
      UnmodifiableListView<UserScript>([
        UserScript(
          source: EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      ]);

  static void registerSniffOnlyHandler({
    required InAppWebViewController controller,
    required void Function(String url, String mediaType, Map<String, String> headers) onMediaDetected,
  }) =>
      EmbeddedWebviewContentResolver.registerUnifiedMediaSniffHandler(controller, onDetected: onMediaDetected);

  static Future<void> injectSniffOnlyScript({
    required InAppWebViewController controller,
    required String currentUrl,
  }) async {
    if (isBlankPage(currentUrl)) return;
    try {
      await controller.evaluateJavascript(source: EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs);
    } catch (_) {}
  }

  /// Android 默认使用 Texture Layer Hybrid Composition，避免 `initExpensiveAndroidView` 滚动掉帧
  static bool shouldUseHybridComposition({bool? isAndroidOverride}) {
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    return !isAndroid;
  }

  /// 仅在非 Windows 且确需拦截（非轻量模式 / 有媒体监听 / 有启用广告拦截规则）时启用同步请求拦截
  static bool shouldUseInterceptRequest({
    required bool lightweight,
    required bool hasMediaListener,
    required bool hasAdBlockRules,
    bool sniffOnlyNonBlocking = false,
    bool? isWindowsOverride,
  }) {
    if (isWindowsOverride ?? Platform.isWindows) return false;
    if (lightweight && sniffOnlyNonBlocking) return hasAdBlockRules;
    return !lightweight || hasMediaListener || hasAdBlockRules;
  }

  /// 仅在有媒体监听或调试捕获开启时注入 `OnLoadResourceJS`（否则插件会默认开启 `PerformanceObserver` 上报每个子资源）
  static bool shouldUseOnLoadResource({
    required bool hasMediaListener,
    required bool debugCaptureEnabled,
  }) =>
      hasMediaListener || debugCaptureEnabled;

  /// 规范化浏览器初始 UA：移动端空/`auto` 及规则默认 `desktop`（非显式锁定）自动回落 `mobile`
  static String resolveInitialBrowserUa({
    required String? propUa,
    bool uaExplicit = false,
    bool? isMobileOverride,
  }) {
    final isMobile = isMobileOverride ?? (Platform.isAndroid || Platform.isIOS);
    final raw = (propUa ?? '').trim();
    final lower = raw.toLowerCase();
    if (raw.isEmpty || lower == 'auto' || lower == 'system' || lower == 'default') {
      return isMobile ? 'mobile' : 'desktop';
    }
    if (isMobile && !uaExplicit && (lower == 'desktop' || lower == 'pc' || lower == 'pc_ua')) {
      return 'mobile';
    }
    return raw;
  }

  static InAppWebViewSettings buildSettings({
    required EmbeddedWebviewConfig cfg,
    required bool allowNewTabs,
    bool? useShouldInterceptRequest,
    bool? useHybridComposition,
    bool? useOnLoadResource,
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
      useHybridComposition: useHybridComposition ?? shouldUseHybridComposition(),
      useShouldInterceptRequest: useShouldInterceptRequest ?? !Platform.isWindows,
      useOnLoadResource: useOnLoadResource ?? false,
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

  static Widget buildInlineProgressBar(ValueNotifier<({bool loading, int progress})> notifier) {
    return ValueListenableBuilder<({bool loading, int progress})>(
      valueListenable: notifier,
      builder: (_, s, __) => (!s.loading || s.progress >= 100)
          ? const SizedBox.shrink()
          : LinearProgressIndicator(value: s.progress > 0 ? s.progress / 100.0 : null, minHeight: 2),
    );
  }

  static Widget buildProgressOverlay(ValueNotifier<({bool loading, int progress})> notifier) {
    return ValueListenableBuilder<({bool loading, int progress})>(
      valueListenable: notifier,
      builder: (_, s, __) => (!s.loading || s.progress >= 100)
          ? const SizedBox.shrink()
          : Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: buildInlineProgressBar(notifier))),
    );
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
