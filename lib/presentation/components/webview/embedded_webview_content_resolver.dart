import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/auth/oidc_webview_bridge.dart';
import '../../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../../core/market/import/rule_click_import_handler.dart';
import '../../../core/player/local_ephemeral_html_handler.dart';
import '../../../core/player/local_hiker_x5_sync_handler.dart';
import '../../../core/player/local_media_proxy_service.dart';
import 'embedded_webview_actions_helper.dart';
import 'embedded_webview_lazy_action_runner.dart';

/// 内嵌 WebView 内容源解析、LazyRule 求值与播放列表路由辅助器
class EmbeddedWebviewContentResolver {
  EmbeddedWebviewContentResolver._();

  static void ensureX5SyncBridgeRegistered() {
    LocalHikerX5SyncHandler.lazyRuleEvaluator ??= ({
      required String lazyExpr,
      required String currentUrl,
      String? inputOverride,
      String? ruleTitle,
    }) =>
        evaluateFbaLazyRule(
          lazyExpr,
          currentUrl: currentUrl,
          inputOverride: inputOverride,
          ruleTitle: ruleTitle,
        );
  }

  static Future<bool> handleCreateWindow(
    InAppWebViewController controller,
    CreateWindowAction action, {
    required String currentUrl,
    String? ruleTitle,
    BuildContext? context,
    void Function(bool refresh)? onBackRequested,
  }) async {
    final uri = action.request.url;
    if (uri == null) return false;
    final policy = handleOverrideUrlLoading(
      uri,
      currentUrl: currentUrl,
      ruleTitle: ruleTitle,
      context: context,
      controller: controller,
      onBackRequested: onBackRequested,
    );
    if (policy == NavigationActionPolicy.ALLOW) {
      await controller.loadUrl(urlRequest: action.request);
    }
    return false;
  }

  static bool isDataOrHtml(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.startsWith('data:text/html') ||
        lower.startsWith('data:text/plain') ||
        lower.startsWith('data:application/xhtml+xml') ||
        lower.startsWith('data:image/svg+xml') ||
        lower.startsWith('<!doctype') ||
        lower.startsWith('<html') ||
        lower.startsWith('<div') ||
        lower.startsWith('<body');
  }

  static String extractHtmlContent(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('data:')) return trimmed;
    final commaIndex = trimmed.indexOf(',');
    if (commaIndex == -1) return trimmed;

    final meta = trimmed.substring(0, commaIndex).toLowerCase();
    final payload = trimmed.substring(commaIndex + 1);

    if (meta.contains('base64')) {
      try {
        final normalized = payload.replaceAll(RegExp(r'\s+'), '');
        return utf8.decode(base64Decode(normalized), allowMalformed: true);
      } catch (_) {
        return payload;
      }
    }

    try {
      return Uri.decodeComponent(payload);
    } catch (_) {
      try {
        return Uri.decodeQueryComponent(payload);
      } catch (_) {
        return payload;
      }
    }
  }

  static String? resolveLocalFileContent(String raw) {
    if (raw.startsWith('hiker://files/') || raw.startsWith('file://')) {
      var clean = raw.trim();
      final qIdx = clean.indexOf('?');
      if (qIdx != -1) clean = clean.substring(0, qIdx);
      final hIdx = clean.indexOf('#');
      if (hIdx != -1) clean = clean.substring(0, hIdx);
      try {
        final file = EngineFileSystemBridge.resolveReadableHikerFile(clean);
        if (file != null && file.existsSync()) {
          return file.readAsStringSync();
        }
      } catch (_) {}
    }
    return null;
  }

  static double? parseX5DescHeight(String desc) {
    for (final raw in desc.split('&&')) {
      final trimmed = raw.trim().toLowerCase();
      if (trimmed == '0') return 0;
      final n = double.tryParse(trimmed.replaceAll('px', '').replaceAll('dp', ''));
      if (n != null && n >= 0) return n;
    }
    return null;
  }

  /// 为内联 HTML 提供同源本地 `baseUrl`，避免 `about:blank` 触发 Chromium PNA/CORS 拦截同步桥
  static WebUri resolveInlineBaseUrl() {
    final port = LocalMediaProxyService.instance.port;
    return port > 0 ? WebUri('http://127.0.0.1:$port/__hiker_sandbox') : WebUri('about:blank');
  }

  static final RegExp _referrerMetaPattern = RegExp(
    r'''<meta\b[^>]*\bname\s*=\s*["']?referrer\b''',
    caseSensitive: false,
  );
  static final RegExp _headOpenTagPattern = RegExp(r'<head\b[^>]*>', caseSensitive: false);
  static final RegExp _htmlOpenTagPattern = RegExp(r'<html\b[^>]*>', caseSensitive: false);

  /// 内联/ data: HTML 通过本地环回 HTTP 或 about:blank 作为 baseUrl 加载时，WebView 会自动附带
  /// 该环回地址作为 Referer，导致 `ns.chat.360.cn` 等防盗链图床返回 403。
  /// 原海阔 data:text/html 页面本就不应携带站点 Referer，这里统一注入 no-referrer 策略。
  static String ensureNoReferrerMeta(String html) {
    if (html.trim().isEmpty) return html;
    if (_referrerMetaPattern.hasMatch(html)) return html;
    const meta = '<meta name="referrer" content="no-referrer">';
    final headMatch = _headOpenTagPattern.firstMatch(html);
    if (headMatch != null) {
      return html.replaceRange(headMatch.end, headMatch.end, meta);
    }
    final htmlMatch = _htmlOpenTagPattern.firstMatch(html);
    if (htmlMatch != null) {
      return html.replaceRange(htmlMatch.end, htmlMatch.end, '<head>$meta</head>');
    }
    return '<head>$meta</head>$html';
  }

  static ({
    InAppWebViewInitialData? initialData,
    URLRequest? initialUrlRequest,
    bool shouldRender,
  }) resolveInlineHtmlSource(
    String html, {
    String? rawUrl,
    WebUri? baseUrlOverride,
    bool? isWindowsOverride,
    @visibleForTesting int? portOverride,
  }) {
    final preparedHtml = ensureNoReferrerMeta(html);
    final port = portOverride ?? LocalMediaProxyService.instance.port;
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    final useLoopbackHttp = isWindows &&
        port > 0 &&
        (baseUrlOverride == null || baseUrlOverride.scheme.toLowerCase() != 'file');
    if (useLoopbackHttp) {
      final token = LocalEphemeralHtmlHandler.registerHtml(
        preparedHtml,
        ttl: const Duration(hours: 2),
      );
      final localUrl = LocalEphemeralHtmlHandler.buildLocalUrl(
        port,
        token,
        rawUrl: rawUrl,
      );
      return (
        initialData: null,
        initialUrlRequest: URLRequest(url: WebUri(localUrl)),
        shouldRender: true,
      );
    }
    return (
      initialData: InAppWebViewInitialData(
        data: preparedHtml,
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: baseUrlOverride ?? resolveInlineBaseUrl(),
      ),
      initialUrlRequest: null,
      shouldRender: true,
    );
  }

  static ({
    InAppWebViewInitialData? initialData,
    URLRequest? initialUrlRequest,
    bool shouldRender,
  }) resolveInitialSource(
    String rawUrl,
    Map<String, dynamic>? extra, {
    Map<String, String>? headers,
    bool? isWindowsOverride,
    @visibleForTesting int? portOverride,
  }) {
    final trimmed = rawUrl.trim();
    final extraHtml = extra?['html']?.toString();

    if (isDataOrHtml(trimmed)) {
      return resolveInlineHtmlSource(
        extractHtmlContent(trimmed),
        rawUrl: trimmed,
        isWindowsOverride: isWindowsOverride,
        portOverride: portOverride,
      );
    }
    if (trimmed.startsWith('hiker://files/') || trimmed.startsWith('file://')) {
      final localHtml = resolveLocalFileContent(trimmed);
      if (localHtml != null && localHtml.isNotEmpty) {
        return resolveInlineHtmlSource(
          localHtml,
          rawUrl: trimmed,
          baseUrlOverride: trimmed.startsWith('file://') ? WebUri(trimmed) : resolveInlineBaseUrl(),
          isWindowsOverride: isWindowsOverride,
          portOverride: portOverride,
        );
      }
      return (
        initialData: null,
        initialUrlRequest: URLRequest(url: WebUri(trimmed)),
        shouldRender: true,
      );
    }
    if (extraHtml != null && extraHtml.trim().isNotEmpty) {
      return resolveInlineHtmlSource(
        extraHtml.trim(),
        rawUrl: trimmed,
        isWindowsOverride: isWindowsOverride,
        portOverride: portOverride,
      );
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return (
        initialData: null,
        initialUrlRequest: URLRequest(
          url: WebUri(trimmed),
          headers: (headers != null && headers.isNotEmpty) ? headers : null,
        ),
        shouldRender: true,
      );
    }
    final hasExtraJs = extra?['js'] != null && extra!['js'].toString().trim().isNotEmpty;
    if (!hasExtraJs) {
      return (initialData: null, initialUrlRequest: null, shouldRender: false);
    }
    return resolveInlineHtmlSource(
      '<html><head><meta charset="utf-8"></head><body></body></html>',
      rawUrl: trimmed,
      isWindowsOverride: isWindowsOverride,
      portOverride: portOverride,
    );
  }

  static Future<String> evaluateFbaLazyRule(
    String lazyExpr, {
    required String currentUrl,
    String? inputOverride,
    String? ruleTitle,
    void Function(bool refresh)? onBackRequested,
    VoidCallback? onRefreshRequested,
  }) =>
      EmbeddedWebviewLazyActionRunner.evaluateFbaLazyRule(
        lazyExpr,
        currentUrl: currentUrl,
        inputOverride: inputOverride,
        ruleTitle: ruleTitle,
        onBackRequested: onBackRequested,
        onRefreshRequested: onRefreshRequested,
      );

  static void handleBridgePlayVideos(
    BuildContext context,
    String rawJson, {
    String? ruleTitle,
    bool isMounted = true,
    void Function(String)? onPlayVideos,
  }) =>
      EmbeddedWebviewActionsHelper.handleBridgePlayVideos(
        context,
        rawJson,
        ruleTitle: ruleTitle,
        isMounted: isMounted,
        onPlayVideos: onPlayVideos,
      );

  static bool shouldIgnoreMainFrameError(String description) {
    final desc = description.toLowerCase();
    return desc.contains('stopped') ||
        desc.contains('abort') ||
        desc.contains('cancel') ||
        desc.contains('net::err_aborted') ||
        desc.contains('connection was stopped') ||
        desc.contains('reset');
  }

  static const List<String> _hikerActionPrefixes = [
    'hiker://',
    'select://',
    'input://',
    'confirm://',
    'toast://',
    'pics://',
    'web://',
    'copy://',
    'x5Rule://',
    'video://',
    'js:',
  ];

  static bool shouldEvaluateHikerAction(String decodedTarget) {
    if (decodedTarget.contains('@lazyRule=') || decodedTarget.contains('.js:')) {
      return true;
    }
    return _hikerActionPrefixes.any(decodedTarget.startsWith);
  }

  /// 处理非 HTTP(S) 动作协议跳转拦截
  static NavigationActionPolicy handleOverrideUrlLoading(
    WebUri? uri, {
    required String currentUrl,
    String? ruleTitle,
    BuildContext? context,
    InAppWebViewController? controller,
    void Function(bool refresh)? onBackRequested,
    void Function(String command)? onRuleImportRequested,
  }) {
    if (uri == null) return NavigationActionPolicy.ALLOW;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https' || scheme == 'about' || scheme == 'data' || scheme == 'file') {
      OidcWebviewBridge.instance.syncIfAuthorizeUrl(uri, hasActiveWebView: true);
      return NavigationActionPolicy.ALLOW;
    }
    final rawTarget = uri.toString();
    debugPrint('[HikerEmbeddedWebview] 捕获海阔动作跳转协议: $rawTarget');
    var decodedTarget = rawTarget;
    try {
      decodedTarget = Uri.decodeComponent(rawTarget);
    } catch (_) {}
    if (RuleClickImportHandler.isImportUrl(rawTarget) ||
        RuleClickImportHandler.isImportUrl(decodedTarget)) {
      final cmd = RuleClickImportHandler.isImportUrl(rawTarget) ? rawTarget : decodedTarget;
      if (onRuleImportRequested != null) {
        onRuleImportRequested(cmd);
      } else if (context != null && context.mounted) {
        RuleClickImportHandler.promptAndImport(context, rawCommand: cmd);
      }
      return NavigationActionPolicy.CANCEL;
    }
    if (decodedTarget.startsWith('hiker://page/') &&
        !decodedTarget.contains('@lazyRule=') &&
        !decodedTarget.contains('.js:') &&
        context != null &&
        context.mounted) {
      unawaited(EmbeddedWebviewActionsHelper.handleBridgeOpenSubpage(
        context,
        jsonEncode({'url': decodedTarget, 'rule': ruleTitle ?? ''}),
        fallbackRuleTitle: ruleTitle,
      ));
      return NavigationActionPolicy.CANCEL;
    }
    if (shouldEvaluateHikerAction(decodedTarget)) {
      unawaited(EmbeddedWebviewLazyActionRunner.dispatchWebActionUrl(
        decodedTarget,
        currentUrl: currentUrl,
        ruleTitle: ruleTitle,
        context: context,
        controller: controller,
        onBackRequested: onBackRequested,
      ));
      return NavigationActionPolicy.CANCEL;
    }
    if (context != null &&
        context.mounted &&
        !const {'blob', 'javascript', 'vbscript', 'intent'}.contains(scheme)) {
      unawaited(promptAndLaunchExternalScheme(context, uri));
    }
    return NavigationActionPolicy.CANCEL;
  }

  /// 对未内置处理的第三方应用 Scheme 弹窗确认后再拉起外部应用，避免静默失败或静默越权跳转
  static Future<bool> promptAndLaunchExternalScheme(
    BuildContext context,
    Uri uri, {
    bool Function(String scheme)? confirmOverride,
  }) async {
    if (confirmOverride != null) {
      if (!confirmOverride(uri.scheme)) return false;
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    if (!context.mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('打开外部应用'),
        content: Text('当前页面请求跳转至外部协议 "${uri.scheme}://"，是否继续打开？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('允许打开')),
        ],
      ),
    );
    if (confirmed != true) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// 对齐海阔 X5Extra.canBack：开启后优先响应系统返回进行 WebView 后退
  static Widget wrapCanBackPopScope({
    required bool canBackEnabled,
    required bool webCanGoBack,
    required InAppWebViewController? controller,
    required Widget child,
  }) {
    if (!canBackEnabled) return child;
    return PopScope(
      canPop: !webCanGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || controller == null) return;
        if (await controller.canGoBack()) {
          await controller.goBack();
        }
      },
      child: child,
    );
  }

  /// 注册海阔 X5 扩展 JS 桥接处理器
  static void registerX5ExtraHandlers(
    InAppWebViewController controller, {
    required BuildContext Function() contextProvider,
    required bool Function() isMounted,
    required String currentUrl,
    String Function()? currentUrlProvider,
    String? ruleTitle,
    void Function(String playlistJson)? onPlayVideos,
    void Function(bool refresh)? onBackRequested,
  }) =>
      EmbeddedWebviewLazyActionRunner.registerX5ExtraHandlers(
        controller,
        contextProvider: contextProvider,
        isMounted: isMounted,
        currentUrl: currentUrl,
        currentUrlProvider: currentUrlProvider,
        ruleTitle: ruleTitle,
        onPlayVideos: onPlayVideos,
        onBackRequested: onBackRequested,
      );

  /// 注册统一的 Windows/移动端 JS 流媒体嗅探上报处理器
  static void registerUnifiedMediaSniffHandler(
    InAppWebViewController controller, {
    required void Function(String url, String mediaType, Map<String, String> headers) onDetected,
  }) =>
      EmbeddedWebviewLazyActionRunner.registerUnifiedMediaSniffHandler(
        controller,
        onDetected: onDetected,
      );
}
