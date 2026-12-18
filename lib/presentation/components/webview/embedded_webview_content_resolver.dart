import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/auth/oidc_webview_bridge.dart';
import '../../../core/engine/audio_queue_cluster.dart';
import '../../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../../core/engine/hiker_debug_console.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/hiker_x5_event_bus.dart';
import '../../../core/market/import/rule_click_import_handler.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/models/rule.dart';

/// 内嵌 WebView 内容源解析、LazyRule 求值与播放列表路由辅助器
class EmbeddedWebviewContentResolver {
  EmbeddedWebviewContentResolver._();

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
      try {
        final file = EngineFileSystemBridge.resolveReadableHikerFile(raw);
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

  /// 解析初始页面数据或请求配置
  static ({
    InAppWebViewInitialData? initialData,
    URLRequest? initialUrlRequest,
    bool shouldRender,
  }) resolveInitialSource(
    String rawUrl,
    Map<String, dynamic>? extra, {
    Map<String, String>? headers,
  }) {
    final trimmed = rawUrl.trim();
    final extraHtml = extra?['html']?.toString();

    if (isDataOrHtml(trimmed)) {
      return (
        initialData: InAppWebViewInitialData(
          data: extractHtmlContent(trimmed),
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: WebUri('about:blank'),
        ),
        initialUrlRequest: null,
        shouldRender: true,
      );
    }
    if (trimmed.startsWith('hiker://files/') || trimmed.startsWith('file://')) {
      final localHtml = resolveLocalFileContent(trimmed);
      if (localHtml != null && localHtml.isNotEmpty) {
        return (
          initialData: InAppWebViewInitialData(
            data: localHtml,
            mimeType: 'text/html',
            encoding: 'utf-8',
            baseUrl: WebUri('about:blank'),
          ),
          initialUrlRequest: null,
          shouldRender: true,
        );
      }
      return (
        initialData: null,
        initialUrlRequest: URLRequest(url: WebUri(trimmed)),
        shouldRender: true,
      );
    }
    if (extraHtml != null && extraHtml.trim().isNotEmpty) {
      return (
        initialData: InAppWebViewInitialData(
          data: extraHtml.trim(),
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: WebUri('about:blank'),
        ),
        initialUrlRequest: null,
        shouldRender: true,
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
    return (
      initialData: InAppWebViewInitialData(
        data: '<html><head><meta charset="utf-8"></head><body></body></html>',
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: WebUri('about:blank'),
      ),
      initialUrlRequest: null,
      shouldRender: true,
    );
  }

  static Future<String> evaluateFbaLazyRule(
    String lazyExpr, {
    required String currentUrl,
    String? inputOverride,
    String? ruleTitle,
    void Function(bool refresh)? onBackRequested,
    VoidCallback? onRefreshRequested,
  }) async {
    final action = HikerActionParser.parseScriptAction(lazyExpr);
    final code = action?.executionCode ?? lazyExpr;
    if (code.trim().isEmpty) return '';
    HikerRule? rule;
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      rule = await AppDatabase.instance.getRuleByTitle(ruleTitle);
    }
    final activeRule = rule ??
        HikerRule(
          id: 'x5_bridge',
          title: ruleTitle ?? 'x5',
          url: currentUrl,
        );
    final runner = HikerIsolateRunner(rule: activeRule, timeout: const Duration(seconds: 25));
    if (onBackRequested != null) runner.onBack = onBackRequested;
    if (onRefreshRequested != null) runner.onRefresh = onRefreshRequested;
    try {
      final effectiveInput = (inputOverride != null && inputOverride.trim().isNotEmpty)
          ? inputOverride.trim()
          : (action?.baseUrl ?? currentUrl);
      await runner.initSandbox(
        currentUrl: currentUrl,
        input: effectiveInput,
      );
      final items = await runner.executeCode('js:$code', fromAction: true);
      if (items.isEmpty) return '';
      return items.first.url?.isNotEmpty == true ? items.first.url! : items.first.title;
    } catch (e) {
      HikerDebugConsole.instance.record(
        ruleTitle: activeRule.title,
        message: 'fba.parseLazyRule error: $e',
        level: 'error',
      );
      return '';
    } finally {
      runner.dispose();
    }
  }

  static void handleBridgePlayVideos(
    BuildContext context,
    String rawJson, {
    String? ruleTitle,
    bool isMounted = true,
    void Function(String)? onPlayVideos,
  }) {
    if (onPlayVideos != null) {
      onPlayVideos(rawJson);
      return;
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List && decoded.isNotEmpty) {
        AudioTrack? currentTrack;
        final List<AudioTrack> playlist = [];
        for (final item in decoded) {
          if (item is Map) {
            final rawTitle = item['title']?.toString() ?? '未知音频';
            final rawUrl = item['url']?.toString() ?? '';
            final cleanUrl = HikerActionParser.extractUrlAndHeaders(rawUrl).url.trim();
            final isUse = item['use'] == true;
            if (cleanUrl.isNotEmpty) {
              final rawArtist = item['artist']?.toString() ?? item['author']?.toString();
              final splitMeta = AudioQueueCluster.splitTitleAndArtist(
                rawTitle,
                desc: rawArtist,
                fallbackRuleTitle: ruleTitle,
                defaultArtist: AudioMetadataCleaner.cleanArtist(ruleTitle, fallbackArtist: '音频'),
              );
              final cover = (item['pic'] ?? item['pic_url'] ?? item['img'] ?? item['cover'])?.toString();
              final lyric = (item['lyric'] ?? item['lrc'])?.toString();
              final track = AudioTrack(
                id: rawUrl,
                title: splitMeta.title,
                artist: splitMeta.artist,
                url: rawUrl,
                coverUrl: (cover != null && cover.trim().isNotEmpty) ? cover.trim() : null,
                lyric: (lyric != null && lyric.trim().isNotEmpty) ? lyric : null,
                ruleTitle: ruleTitle,
                sourceUrl: rawUrl,
              );
              playlist.add(track);
              if (isUse) currentTrack = track;
            }
          }
        }
        currentTrack ??= playlist.isNotEmpty ? playlist.first : null;
        if (currentTrack != null && isMounted) {
          HikerMediaRouter.openAudio(context, currentTrack, playlist: playlist);
        }
      }
    } catch (e) {
      debugPrint('[HikerEmbeddedWebview] playVideos parse error: $e');
    }
  }

  static bool shouldIgnoreMainFrameError(String description) {
    final desc = description.toLowerCase();
    return desc.contains('stopped') ||
        desc.contains('abort') ||
        desc.contains('cancel') ||
        desc.contains('net::err_aborted') ||
        desc.contains('connection was stopped') ||
        desc.contains('reset');
  }

  static bool shouldEvaluateHikerAction(String decodedTarget) {
    return decodedTarget.contains('@lazyRule=') ||
        decodedTarget.contains('.js:') ||
        decodedTarget.startsWith('hiker://') ||
        decodedTarget.startsWith('select://') ||
        decodedTarget.startsWith('input://') ||
        decodedTarget.startsWith('confirm://') ||
        decodedTarget.startsWith('toast://');
  }

  /// 处理非 HTTP(S) 动作协议跳转拦截
  static NavigationActionPolicy handleOverrideUrlLoading(
    WebUri? uri, {
    required String currentUrl,
    String? ruleTitle,
    BuildContext? context,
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
    if (shouldEvaluateHikerAction(decodedTarget)) {
      evaluateFbaLazyRule(decodedTarget, currentUrl: currentUrl, ruleTitle: ruleTitle);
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
    String? ruleTitle,
    void Function(String playlistJson)? onPlayVideos,
    void Function(bool refresh)? onBackRequested,
  }) {
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgePlayVideos',
      callback: (args) {
        final raw = args.isNotEmpty ? args[0].toString() : '[]';
        handleBridgePlayVideos(
          contextProvider(),
          raw,
          ruleTitle: ruleTitle,
          isMounted: isMounted(),
          onPlayVideos: onPlayVideos,
        );
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeLog',
      callback: (args) {
        HikerDebugConsole.instance.record(
          ruleTitle: ruleTitle ?? 'X5WebView',
          message: args.isNotEmpty ? args[0].toString() : '',
        );
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeX5Action',
      callback: (args) {
        final action = args.isNotEmpty ? args[0].toString() : '';
        final payload = args.length > 1 ? args[1].toString() : '';
        if (action == 'refreshUrl') {
          HikerX5EventBus.instance.emitRefreshUrl(payload, ruleTitle: ruleTitle);
        } else if (action == 'refreshDesc') {
          HikerX5EventBus.instance.emitRefreshDesc(payload, ruleTitle: ruleTitle);
        }
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeParseLazyRule',
      callback: (args) => evaluateFbaLazyRule(
        args.isNotEmpty ? args[0].toString() : '',
        currentUrl: currentUrl,
        inputOverride: args.length > 1 ? args[1]?.toString() : null,
        ruleTitle: ruleTitle,
        onBackRequested: onBackRequested,
      ),
    );
  }

  /// 注册统一的 Windows/移动端 JS 流媒体嗅探上报处理器
  static void registerUnifiedMediaSniffHandler(
    InAppWebViewController controller, {
    required void Function(String url, String mediaType, Map<String, String> headers) onDetected,
  }) {
    controller.addJavaScriptHandler(
      handlerName: 'dcDslMediaDetected',
      callback: (args) {
        if (args.isEmpty) return;
        try {
          final raw = args.first;
          final map = raw is Map
              ? Map<String, dynamic>.from(raw)
              : Map<String, dynamic>.from(jsonDecode(raw.toString()) as Map);
          final url = '${map['url'] ?? ''}'.trim();
          if (url.isEmpty) return;
          final mediaType = '${map['mediaType'] ?? 'video'}'.trim();
          final rawHeaders = map['headers'];
          final headers = <String, String>{};
          if (rawHeaders is Map) {
            for (final e in rawHeaders.entries) {
              final k = e.key.toString().trim();
              final v = e.value?.toString().trim() ?? '';
              if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
            }
          }
          onDetected(url, mediaType, headers);
        } catch (_) {}
      },
    );
  }
}
