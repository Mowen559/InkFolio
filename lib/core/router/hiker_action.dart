import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../browser/hiker_browser_service.dart';
import '../engine/hiker_ui_actions.dart';
import '../player/player_launch_guard.dart';
import 'action/action_page_nav_executor.dart';
import 'action/action_params_and_prompt.dart';
import 'action/action_rule_nav_helper.dart';
import 'action/page_title_resolver.dart';
import 'action_script_handler.dart';
import 'hiker_action_parser.dart';
import 'hiker_media_router.dart';

/// 海阔视界自定义协议与用户交互分发总枢 (HikerActionDispatcher)
/// 完整复刻 PC 端同构路由协议：
/// 1. 多动作流水线 (Action Pipeline: toast://xxx;@lazyRule=...) 管道拆分与连续执行
/// 2. 脚本协议 (@lazyRule, @rule, input://, select://, confirm://) 安全沙箱求值、UI Actions 动态派发与递归分流
/// 3. 交互式原生协议 (input://, select://, confirm://) 弹窗与回调闭环
/// 4. 二级子页面协议 (hiker://page/{path}) 独立路由与参数继承
/// 5. 影视流媒体、有声听书、漫画图集、小说阅读与 Txt 大文本容器智能分发
class HikerActionDispatcher {
  /// 解析子页面/详情页优先展示标题（多级可读回退并屏蔽内部协议/编码串）
  static String resolvePageTitle(
    RuleItem? item,
    String fallback, {
    String? targetUrl,
    HikerRule? rule,
    String? subpagePath,
    String defaultLabel = '详情页',
  }) =>
      PageTitleResolver.resolve(
        item: item,
        targetUrl: targetUrl,
        rule: rule,
        subpagePath: subpagePath,
        fallback: fallback,
        defaultLabel: defaultLabel,
      );

  /// 清洗页面标题，屏蔽内部协议与富文本标签
  static String? sanitizePageTitle(String? raw) => PageTitleResolver.sanitize(raw);

  /// 提取并深度聚合页面级参数 (PageParams / MY_PARAMS)
  static Map<String, dynamic> extractPageParams(
    RuleItem? item,
    String? targetUrl, [
    Map<String, dynamic>? inheritedParams,
  ]) =>
      ActionParamsAndPrompt.extractPageParams(item, targetUrl, inheritedParams);

  /// 解析子页面沙箱实际 MY_URL（支持 extra.url 兜底注入）
  static String resolveSubpageExecutionUrl(String targetUrl, RuleItem? item) =>
      ActionParamsAndPrompt.resolveSubpageExecutionUrl(targetUrl, item);

  /// 条目点击总入口
  static Future<void> dispatchClick({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl,
            {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    void Function(bool refresh)? onBack,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (ActionParamsAndPrompt.isNoOpEmptyUrl(rawUrl)) return;

    await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: '${rule.title}|${item.title}|$rawUrl',
      () async {
        final pipeline = HikerActionParser.splitActionPipeline(rawUrl);
        if (pipeline.length > 1) {
          for (final singleAction in pipeline) {
            if (!context.mounted) break;
            await _dispatchSingleAction(
              context: context,
              item: item.copyWith(url: singleAction),
              rule: rule,
              onVarChanged: onVarChanged,
              onRefresh: onRefresh,
              onPlayVideo: onPlayVideo,
              onUpdateItems: onUpdateItems,
              onReplaceSingleItem: onReplaceSingleItem,
              onUiAction: onUiAction,
              onForwardSubpage: onForwardSubpage,
              onForwardDetail: onForwardDetail,
              onSwitchRule: onSwitchRule,
              onBack: onBack,
              currentUrl: currentUrl,
              currentHtml: currentHtml,
              currentItems: currentItems,
            );
          }
          return;
        }

        await _dispatchSingleAction(
          context: context,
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
          onSwitchRule: onSwitchRule,
          onBack: onBack,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
          currentItems: currentItems,
        );
      },
    );
  }

  static Future<void> _dispatchSingleAction({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl,
            {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    void Function(bool refresh)? onBack,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (ActionParamsAndPrompt.isNoOpEmptyUrl(rawUrl)) return;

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
      var targetCaptchaUrl = item.extra['captchaUrl']?.toString() ?? rawUrl;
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
        ua: rule.ua,
        onVerified: () => onRefresh(),
      );
      return;
    }

    final reader = HikerActionParser.parseReaderNavigation(rawUrl);
    final ruleNav =
        reader == null ? HikerActionParser.parseRuleAction(rawUrl) : null;
    if (ruleNav != null) {
      await ActionRuleNavHelper.handleRuleNavAction(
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
        onBack: onBack,
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
        currentItems: currentItems,
      );
      return;
    }

    var scriptAction =
        reader == null ? HikerActionParser.parseScriptAction(rawUrl) : null;
    if (scriptAction == null &&
        reader == null &&
        ((item.colType == ArticleColType.input &&
                !HikerActionParser.isUriScheme(rawUrl)) ||
            HikerActionParser.isDirectInputJsUrl(rawUrl))) {
      scriptAction = HikerScriptAction(
        baseUrl: 'hiker://empty',
        code: rawUrl,
        marker: 'eval',
      );
    }
    if (scriptAction != null) {
      await ActionScriptHandler.handleScriptAction(
        context: context,
        action: scriptAction,
        item: item,
        rule: rule,
        dispatchClick: dispatchClick,
        handleRuleNavAction: ActionRuleNavHelper.handleRuleNavAction,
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
        currentItems: currentItems,
      );
      return;
    }

    final nav = reader ??
        HikerActionParser.parseNavigation(
          rawUrl,
          preferAudio: HikerMediaRouter.prefersAudio(rule),
        );
    await ActionPageNavExecutor.execute(
      context: context,
      nav: nav,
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
      onSwitchRule: onSwitchRule,
      onBack: onBack,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
      currentItems: currentItems,
    );
  }

  /// 判断链接是否属于多媒体/音视频直链
  static bool isMediaUrl(String rawUrl) =>
      HikerActionParser.parseMediaNavigation(rawUrl) != null;

  static String extractInteractionPrompt(String baseUrl,
          {required String defaultPrompt}) =>
      ActionParamsAndPrompt.extractInteractionPrompt(baseUrl,
          defaultPrompt: defaultPrompt);

  static String extractInteractionDefaultValue(String baseUrl,
          {Map<String, dynamic>? extra}) =>
      ActionParamsAndPrompt.extractInteractionDefaultValue(baseUrl,
          extra: extra);
}
