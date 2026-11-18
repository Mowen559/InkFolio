import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../../presentation/components/col_types/interactive_input_tile.dart';
import '../browser/hiker_browser_service.dart';
import '../engine/hiker_ui_actions.dart';
import 'action_navigation_handler.dart';
import 'action_script_handler.dart';
import 'hiker_action_parser.dart';
import 'hiker_media_router.dart';

export 'action_models.dart';

/// 海阔视界自定义协议与用户交互分发总枢 (HikerActionDispatcher)
/// 完整复刻 PC 端同构路由协议：
/// 1. 多动作流水线 (Action Pipeline: toast://xxx;@lazyRule=...) 管道拆分与连续执行
/// 2. 脚本协议 (@lazyRule, @rule, lazyRule=.js:) 安全沙箱求值、UI Actions 动态派发与递归分流
/// 3. 交互式原生协议 (input://, select://, confirm://) 弹窗与回调闭环
/// 4. 二级子页面协议 (hiker://page/{path}) 独立路由与参数继承
/// 5. 影视流媒体、有声听书、漫画图集、小说阅读与 Txt 大文本容器智能分发
class HikerActionDispatcher {
  static bool _isNoOpEmptyUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed == 'hiker://empty') return true;
    if (HikerActionParser.parseReaderNavigation(trimmed) != null) return false;
    final stripped = trimmed.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '').trim();
    if ((stripped.isEmpty || stripped == 'hiker://empty') &&
        !trimmed.contains('lazyRule=') &&
        !trimmed.contains('lazy=') &&
        !trimmed.contains('rule=') &&
        !trimmed.contains('input://') &&
        !trimmed.contains('select://') &&
        !trimmed.contains('confirm://') &&
        !trimmed.contains('js:')) {
      return true;
    }
    return false;
  }

  /// 提取并深度聚合页面级参数 (PageParams / MY_PARAMS)
  /// 1. 解析目标 URL query 参数 (例如 hiker://page/detail?id=123)
  /// 2. 深度合并父条目的 item.extra、item.extra['pageParams']、item.extra['params']
  /// 3. 继承上一级栈帧的 inheritedParams
  static Map<String, dynamic> extractPageParams(
    RuleItem? item,
    String? targetUrl, [
    Map<String, dynamic>? inheritedParams,
  ]) {
    final merged = <String, dynamic>{};

    // A. 继承上层栈帧参数 (如存在)
    if (inheritedParams != null && inheritedParams.isNotEmpty) {
      merged.addAll(inheritedParams);
    }

    // B. 合并父条目自身 extra 及其嵌套属性
    if (item != null && item.extra.isNotEmpty) {
      for (final entry in item.extra.entries) {
        final k = entry.key;
        final v = entry.value;
        if ((k == 'pageParams' || k == 'params') && v is Map) {
          merged.addAll(Map<String, dynamic>.from(v));
        } else if ((k == 'pageParams' || k == 'params') && v is String) {
          try {
            final parsed = jsonDecode(v);
            if (parsed is Map) {
              merged.addAll(Map<String, dynamic>.from(parsed));
            }
          } catch (_) {}
        } else {
          merged[k] = v;
        }
      }
    }

    // C. 条目兜底关键属性合并 (如 title)
    if (item != null && item.title.isNotEmpty && !merged.containsKey('title')) {
      merged['title'] = item.title;
    }

    // D. 提取 targetUrl 中的 Query 查询参数 (优先级最高，覆盖同名项)
    if (targetUrl != null && targetUrl.isNotEmpty) {
      try {
        final clean = targetUrl.split('#')[0];
        final qIdx = clean.indexOf('?');
        if (qIdx != -1) {
          final qs = clean.substring(qIdx + 1);
          final pairs = qs.split('&');
          for (final pair in pairs) {
            if (pair.isEmpty) continue;
            final kv = pair.split('=');
            final k = Uri.decodeQueryComponent(kv[0]);
            final v = kv.length > 1 ? Uri.decodeQueryComponent(kv[1]) : '';
            merged[k] = v;
          }
        }
      } catch (_) {}
    }

    return merged;
  }

  /// 条目点击总入口
  static Future<void> dispatchClick({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    final rawUrl = (item.url ?? '').trim();

    // 0-A. input 交互组件预处理：先按规则作用域落盘 extra.onChange，必要时把复杂 onChange 脚本带入提交链路
    String? pendingOnChangeCode;
    if (item.colType == ArticleColType.input) {
      final rawOnChange = item.extra['onChange']?.toString().trim() ?? '';
      if (rawOnChange.isNotEmpty) {
        final sync = InteractiveInputTile.syncOnChange(
          rawOnChange,
          item.input ?? '',
          ruleTitle: rule.title,
        );
        await sync.writeFuture;
        if (!sync.handled) {
          pendingOnChangeCode = rawOnChange;
        }
      }
      if (!context.mounted) return;
      if (_isNoOpEmptyUrl(rawUrl)) {
        if (pendingOnChangeCode != null) {
          await ActionScriptHandler.executeScriptAndDispatch(
            context: context,
            code: pendingOnChangeCode,
            inputVal: item.input ?? '',
            rule: rule,
            item: item,
            currentUrl: currentUrl ?? rule.url,
            currentHtml: currentHtml,
            dispatchClick: dispatchClick,
            extractPageParams: extractPageParams,
            onVarChanged: onVarChanged,
            onRefresh: onRefresh,
            onPlayVideo: onPlayVideo,
            onBack: onBack,
            onUpdateItems: onUpdateItems,
            onReplaceSingleItem: onReplaceSingleItem,
            onUiAction: onUiAction,
            onForwardSubpage: onForwardSubpage,
            onForwardDetail: onForwardDetail,
          );
        }
        return;
      }
      if (HikerActionParser.isDirectInputJsUrl(rawUrl)) {
        final effectiveCode = pendingOnChangeCode != null
            ? 'try { $pendingOnChangeCode } catch (_) {}\n$rawUrl'
            : rawUrl;
        await ActionScriptHandler.executeScriptAndDispatch(
          context: context,
          code: effectiveCode,
          inputVal: item.input ?? '',
          rule: rule,
          item: item,
          currentUrl: currentUrl ?? rule.url,
          currentHtml: currentHtml,
          dispatchClick: dispatchClick,
          extractPageParams: extractPageParams,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onBack: onBack,
          onUpdateItems: onUpdateItems,
          onReplaceSingleItem: onReplaceSingleItem,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
        );
        return;
      }
    }

    if (_isNoOpEmptyUrl(rawUrl)) return;

    // 0. 多动作流水线管道切分 (如 "toast://解析中...;@lazyRule=.js:code" 或 "copy://xxx;toast://成功")
    final pipeline = HikerActionParser.splitActionPipeline(rawUrl);
    if (pipeline.length > 1) {
      for (final singleAction in pipeline) {
        if (!context.mounted) break;
        final subItem = item.copyWith(url: singleAction);
        await _dispatchSingleAction(
          context: context,
          item: subItem,
          rule: rule,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onBack: onBack,
          onUpdateItems: onUpdateItems,
          onReplaceSingleItem: onReplaceSingleItem,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
          onSwitchRule: onSwitchRule,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
        );
      }
      return;
    }

    // 单动作调度
    await _dispatchSingleAction(
      context: context,
      item: item,
      rule: rule,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onBack: onBack,
      onUpdateItems: onUpdateItems,
      onReplaceSingleItem: onReplaceSingleItem,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onSwitchRule: onSwitchRule,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
      pendingOnChangeCode: pendingOnChangeCode,
    );
  }

  /// 处理单一动作
  static Future<void> _dispatchSingleAction({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
    String? pendingOnChangeCode,
  }) async {
    var rawUrl = (item.url ?? '').trim();
    if (_isNoOpEmptyUrl(rawUrl)) return;

    // 对齐海阔 input 直接协议 URL 占位符（如 https://example.com/search?wd=** 或 hiker://page/s?k=**）
    if (item.colType == ArticleColType.input &&
        rawUrl.contains('**') &&
        !HikerActionParser.isDirectInputJsUrl(rawUrl) &&
        HikerActionParser.parseScriptAction(rawUrl) == null &&
        (item.input ?? '').isNotEmpty) {
      rawUrl = rawUrl.replaceAll('**', item.input!);
      item = item.copyWith(url: rawUrl);
    }

    // A-1. 智能安全验证盾与人机质询拦截 (Cloudflare 5s / DDoS-Guard / WAF / captcha://)
    final isCaptchaItem = item.extra['isCaptchaShield'] == true ||
        item.extra['captchaUrl'] != null ||
        rawUrl.startsWith('captcha://') ||
        rawUrl.startsWith('challenge://') ||
        (RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false)
                .hasMatch(item.title) &&
            (rawUrl.startsWith('http://') ||
                rawUrl.startsWith('https://') ||
                rawUrl.startsWith('captcha://') ||
                rawUrl.startsWith('challenge://')));

    if (isCaptchaItem) {
      String targetCaptchaUrl = item.extra['captchaUrl']?.toString() ?? rawUrl;
      targetCaptchaUrl = targetCaptchaUrl
          .replaceFirst(RegExp(r'^(?:captcha|challenge):\/\/'), '')
          .trim();
      if (targetCaptchaUrl.isEmpty || targetCaptchaUrl == 'hiker://empty') {
        targetCaptchaUrl = currentUrl ?? rule.url;
      }
      if (targetCaptchaUrl.startsWith('//')) {
        targetCaptchaUrl = 'https:$targetCaptchaUrl';
      }
      await HikerBrowserService.instance.openCaptchaModal(
        context,
        url: targetCaptchaUrl,
        ruleTitle: rule.title,
        onVerified: onRefresh,
      );
      return;
    }

    // A0. 优先尝试解析为二级页面内联规则动作 (@rule=，如 https://...#immersiveTheme#@rule=js:$.require("erji"))
    final reader = HikerActionParser.parseReaderNavigation(rawUrl);
    final ruleNav =
        reader == null ? HikerActionParser.parseRuleAction(rawUrl) : null;
    if (ruleNav != null) {
      await _handleRuleNavAction(
        context: context,
        action: ruleNav,
        item: item,
        rule: rule,
        onVarChanged: onVarChanged,
        onRefresh: onRefresh,
        onPlayVideo: onPlayVideo,
        onUpdateItems: onUpdateItems,
        onReplaceSingleItem: onReplaceSingleItem,
        onUiAction: onUiAction,
        onForwardSubpage: onForwardSubpage,
        onForwardDetail: onForwardDetail,
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
      );
      return;
    }

    // A. 优先尝试解析为脚本动作 (例如 @lazyRule, @lazy, input://, select://, confirm://)
    final parsedScript =
        reader == null ? HikerActionParser.parseScriptAction(rawUrl) : null;
    final scriptAction = parsedScript ??
        (reader == null &&
                item.colType == ArticleColType.input &&
                HikerActionParser.isDirectInputJsUrl(rawUrl)
            ? HikerScriptAction(
                baseUrl: 'hiker://empty',
                code: rawUrl,
                marker: 'eval',
              )
            : null);
    if (scriptAction != null) {
      final effectiveAction = (pendingOnChangeCode != null &&
              scriptAction.marker != 'rule' &&
              !scriptAction.isSelector)
          ? HikerScriptAction(
              baseUrl: scriptAction.baseUrl,
              code: 'try { $pendingOnChangeCode } catch (_) {}\n${scriptAction.code}',
              marker: scriptAction.marker,
              extra: scriptAction.extra,
              isSelector: scriptAction.isSelector,
            )
          : scriptAction;
      await ActionScriptHandler.handleScriptAction(
        context: context,
        action: effectiveAction,
        item: item,
        rule: rule,
        dispatchClick: dispatchClick,
        handleRuleNavAction: _handleRuleNavAction,
        extractPageParams: extractPageParams,
        onVarChanged: onVarChanged,
        onRefresh: onRefresh,
        onPlayVideo: onPlayVideo,
        onBack: onBack,
        onUpdateItems: onUpdateItems,
        onReplaceSingleItem: onReplaceSingleItem,
        onUiAction: onUiAction,
        onForwardSubpage: onForwardSubpage,
        onForwardDetail: onForwardDetail,
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
      );
      return;
    }

    // B. 解析为标准导航动作 (如 toast://, copy://, share://, pics://, hiker://page, video:// 等)
    final nav = reader ??
        HikerActionParser.parseNavigation(
          rawUrl,
          preferAudio: HikerMediaRouter.prefersAudio(rule),
        );
    await _handleNavigationAction(
      context: context,
      nav: nav,
      item: item,
      rule: rule,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onBack: onBack,
      onUpdateItems: onUpdateItems,
      onReplaceSingleItem: onReplaceSingleItem,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onSwitchRule: onSwitchRule,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
    );
  }

  /// 判断链接是否属于多媒体/音视频直链
  static bool isMediaUrl(String rawUrl) =>
      ActionMediaParser.isMediaUrl(rawUrl);

  /// 处理二级页面内联规则动作 (@rule=)
  /// 严格对齐 Android 原生海阔视界规范：优先识别影视卡片流转至影视二级详情，并完整透传 inlineRule
  static Future<void> _handleRuleNavAction({
    required BuildContext context,
    required HikerRuleNavAction action,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    String? currentUrl,
    String? currentHtml,
  }) async {
    await ActionNavigationHandler.handleRuleNavAction(
      context: context,
      action: action,
      item: item,
      rule: rule,
      onRefresh: onRefresh,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
    );
  }

  /// 处理非脚本的标准导航动作
  static Future<void> _handleNavigationAction({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    await ActionNavigationHandler.handleNavigation(
      context: context,
      nav: nav,
      item: item,
      rule: rule,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onBack: onBack,
      isNoOpEmptyUrl: _isNoOpEmptyUrl,
      onUpdateItems: onUpdateItems,
      onReplaceSingleItem: onReplaceSingleItem,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onSwitchRule: onSwitchRule,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
    );
  }
}
