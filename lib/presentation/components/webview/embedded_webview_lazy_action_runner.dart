import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/hiker_debug_console.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/engine/hiker_x5_event_bus.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import 'embedded_webview_actions_helper.dart';
import 'embedded_webview_content_resolver.dart';

/// X5 WebView `fba.parseLazyRule` 与超链接海阔动作协议 (`hiker://` / `.js:` / `@lazyRule=`) 执行器
class EmbeddedWebviewLazyActionRunner {
  EmbeddedWebviewLazyActionRunner._();

  static Future<HikerRule> _resolveRuleOrFallback(String? ruleTitle, String currentUrl) async {
    HikerRule? rule;
    if (ruleTitle != null && ruleTitle.trim().isNotEmpty) {
      rule = AppDatabase.getCachedRuleByTitle(ruleTitle.trim());
      if (rule == null && AppDatabase.instance.isDatabaseOpen) {
        try {
          rule = await AppDatabase.instance.getRuleByTitle(ruleTitle.trim());
        } catch (_) {}
      }
    }
    return rule ?? HikerRule(id: 'x5_bridge', title: ruleTitle ?? 'x5', url: currentUrl);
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
    final activeRule = await _resolveRuleOrFallback(ruleTitle, currentUrl);
    final runner = HikerIsolateRunner(rule: activeRule, timeout: const Duration(seconds: 60));
    if (onBackRequested != null) runner.onBack = onBackRequested;
    if (onRefreshRequested != null) runner.onRefresh = onRefreshRequested;
    try {
      final effectiveInput = (inputOverride != null && inputOverride.trim().isNotEmpty)
          ? inputOverride.trim()
          : (action?.baseUrl ?? currentUrl);
      await runner.initSandbox(currentUrl: currentUrl, input: effectiveInput);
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

  /// 执行从 X5 `shouldOverrideUrlLoading` 捕获的海阔动作跳转并跟随产出的页面/媒体/子页目标
  static Future<void> dispatchWebActionUrl(
    String actionUrl, {
    required String currentUrl,
    String? ruleTitle,
    BuildContext? context,
    InAppWebViewController? controller,
    void Function(bool refresh)? onBackRequested,
  }) async {
    final activeRule = await _resolveRuleOrFallback(ruleTitle, currentUrl);
    if (context != null && context.mounted) {
      await HikerActionDispatcher.dispatchClick(
        context: context,
        item: RuleItem(title: ruleTitle ?? activeRule.title, url: actionUrl),
        rule: activeRule,
        onVarChanged: (k, v) => HikerIsolateRunner.enqueueVarWrite(k, v, activeRule.title),
        onRefresh: () => controller?.reload(),
        onBack: onBackRequested,
        onUiAction: (HikerUiAction _) {},
        onPlayVideo: (videoUrl, title) {
          EmbeddedWebviewActionsHelper.handleBridgePlayVideos(
            context,
            jsonEncode([
              {'title': title.isNotEmpty ? title : '视频', 'url': videoUrl},
            ]),
            ruleTitle: activeRule.title,
            isMounted: context.mounted,
          );
        },
        currentUrl: currentUrl,
      );
      return;
    }
    final resolved = await evaluateFbaLazyRule(
      actionUrl,
      currentUrl: currentUrl,
      ruleTitle: ruleTitle,
      onBackRequested: onBackRequested,
    );
    if (resolved.isNotEmpty &&
        (resolved.startsWith('http://') || resolved.startsWith('https://')) &&
        controller != null) {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(resolved)));
    }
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
  }) {
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgePlayVideos',
      callback: (args) {
        final raw = args.isNotEmpty ? args[0].toString() : '[]';
        EmbeddedWebviewActionsHelper.handleBridgePlayVideos(
          contextProvider(),
          raw,
          ruleTitle: ruleTitle,
          isMounted: isMounted(),
          onPlayVideos: onPlayVideos,
        );
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeOpenSubpage',
      callback: (args) {
        final raw = args.isNotEmpty ? args[0].toString() : '{}';
        EmbeddedWebviewActionsHelper.handleBridgeOpenSubpage(
          contextProvider(),
          raw,
          fallbackRuleTitle: ruleTitle,
          isMounted: isMounted(),
        );
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'hikerBridgeShowPic',
      callback: (args) {
        final raw = args.isNotEmpty ? args[0].toString() : '';
        EmbeddedWebviewActionsHelper.handleBridgeShowPic(
          contextProvider(),
          raw,
          ruleTitle: ruleTitle,
          isMounted: isMounted(),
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
        currentUrl: currentUrlProvider?.call() ?? currentUrl,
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

  /// 将 `refreshUrl` 负载（内联 HTML / HTTP URL）加载至当前 WebView 控制器
  static Future<void> applyRefreshUrlPayload(
    InAppWebViewController? controller,
    String rawPayload,
  ) async {
    final payload = rawPayload.trim();
    if (controller == null || payload.isEmpty) return;
    if (EmbeddedWebviewContentResolver.isDataOrHtml(payload)) {
      final src = EmbeddedWebviewContentResolver.resolveInlineHtmlSource(
        EmbeddedWebviewContentResolver.extractHtmlContent(payload),
        rawUrl: payload,
      );
      if (src.initialUrlRequest != null) {
        await controller.loadUrl(urlRequest: src.initialUrlRequest!);
      } else if (src.initialData != null) {
        await controller.loadData(
          data: src.initialData!.data,
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: src.initialData!.baseUrl,
        );
      }
      return;
    }
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(payload)));
  }
}
