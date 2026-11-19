import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/hiker_ui_actions.dart';
import 'hiker_action_parser.dart';
import 'hiker_media_router.dart';
import '../../presentation/pages/subpage_page.dart';
import '../../presentation/pages/detail_page.dart';
import 'action_models.dart' show HikerSelectResult;
import '../../presentation/pages/novel_reader_page.dart';
import '../../presentation/pages/txt_reader_page.dart';
import '../../presentation/pages/comic_reader_page.dart';
import '../../presentation/pages/downloads_page.dart';
import '../../presentation/pages/favorites_history_page.dart';
import '../../presentation/pages/search_page.dart';
import '../database/app_database.dart';
import '../download/download_service.dart';
import '../../presentation/components/hiker_file_editor_dialog.dart';
import '../../presentation/components/hiker_rich_text.dart';
import '../../presentation/components/hiker_image.dart';
import '../../presentation/components/hiker_select_dialog.dart';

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
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    void Function(bool refresh)? onBack,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final rawUrl = (item.url ?? '').trim();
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

    // 单动作调度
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
  }

  /// 处理单一动作
  static Future<void> _dispatchSingleAction({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    void Function(bool refresh)? onBack,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (_isNoOpEmptyUrl(rawUrl)) return;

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
        ua: rule.ua,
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
        onBack: onBack,
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
        currentItems: currentItems,
      );
      return;
    }

    // A. 优先尝试解析为脚本动作 (例如 @lazyRule, @lazy, input://, select://, confirm://)
    var scriptAction =
        reader == null ? HikerActionParser.parseScriptAction(rawUrl) : null;
    if (scriptAction == null &&
        reader == null &&
        (item.colType == ArticleColType.input ||
            HikerActionParser.isDirectInputJsUrl(rawUrl))) {
      scriptAction = HikerScriptAction(
        baseUrl: 'hiker://empty',
        code: rawUrl,
        marker: 'eval',
      );
    }
    if (scriptAction != null) {
      await _handleScriptAction(
        context: context,
        action: scriptAction,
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
      HikerActionParser.parseMediaNavigation(rawUrl) != null;

  /// 判断带 #isVideo=true# 的视频地址是否为需要无头 WebView 嗅探的网页播放页
  static bool _needsHeadlessSniffing(String url) {
    final clean = url.split(';').first.split('#').first.trim().toLowerCase();
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) return false;
    if (clean.contains('127.0.0.1') || clean.contains('localhost')) return false;
    if (RegExp(r'\.(m3u8|mp4|flv|mkv|webm|mov|ts|mp3|aac|flac|m4a)(\?|$)').hasMatch(clean)) {
      return false;
    }
    return true;
  }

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
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(bool refresh)? onBack,
    String? currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    final cleanTargetUrl = action.targetUrl;
    final inlineRule = action.inlineRule;

    final isMovieType = item.colType == ArticleColType.movie1 ||
        item.colType == ArticleColType.movie2 ||
        item.colType == ArticleColType.movie3 ||
        item.colType == ArticleColType.movie1VerticalPic ||
        item.colType == ArticleColType.movie1VerticalPicBlur;

    final looksLikeDetailUrl = cleanTargetUrl.contains('/qkwtv/') ||
        cleanTargetUrl.contains('/vod/') ||
        cleanTargetUrl.contains('/detail') ||
        cleanTargetUrl.contains('hiker://page/detail') ||
        cleanTargetUrl.contains('/show/') ||
        cleanTargetUrl.contains('/bangumi/') ||
        item.extra['isDetail'] == true ||
        inlineRule.trim().isNotEmpty;

    if (isMovieType || looksLikeDetailUrl) {
      if (onForwardDetail != null) {
        await onForwardDetail(item, cleanTargetUrl, inlineRule: inlineRule);
        return;
      }
      if (context.mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DetailPage(
              rule: rule,
              item: item,
              targetUrl: cleanTargetUrl,
              inlineRule: inlineRule,
            ),
          ),
        );
      }
      return;
    }

    final subpagePath = item.title.isNotEmpty ? item.title : cleanTargetUrl;
    if (onForwardSubpage != null) {
      await onForwardSubpage(item, subpagePath, cleanTargetUrl,
          inlineRule: inlineRule);
      return;
    }
    if (context.mounted) {
      final navFuture = Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SubpagePage(
            rule: rule,
            subpagePath: subpagePath,
            initialTitle: item.title.isNotEmpty ? item.title : null,
            targetUrl: cleanTargetUrl,
            inlineRule: inlineRule,
            parentItem: item,
            parentHtml: currentHtml,
          ),
        ),
      );
      navFuture.then((didRefresh) {
        if (didRefresh == true) onRefresh();
      });
    }
  }

  /// 处理脚本求值与交互协议
  static Future<void> _handleScriptAction({
    required BuildContext context,
    required HikerScriptAction action,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(bool refresh)? onBack,
    required String currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    // 0. @rule= 动态二级子页面协议 (海阔规范核心：创建并导航进入独立二级详情或子页面)
    if (action.marker == 'rule') {
      await _handleRuleNavAction(
        context: context,
        action: HikerRuleNavAction(
          targetUrl: item.url != null && item.url!.contains('@rule=')
              ? item.url!.split('@rule=')[0].trim()
              : action.baseUrl,
          inlineRule: action.code,
        ),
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
        currentUrl: currentUrl,
        currentHtml: currentHtml,
        currentItems: currentItems,
      );
      return;
    }

    // 1. input:// 交互协议
    if (action.marker == 'input') {
      final dynamic extraMap = action.extra ?? item.extra;
      final String? promptFromExtra = extraMap is Map
          ? (extraMap['title'] ?? extraMap['hint'])?.toString()
          : null;
      final prompt = (promptFromExtra != null && promptFromExtra.trim().isNotEmpty)
          ? promptFromExtra.trim()
          : extractInteractionPrompt(action.baseUrl,
              defaultPrompt: item.title.isNotEmpty ? item.title : '请输入内容');
      final defValFromExtra = extraMap is Map
          ? (extraMap['value'] ?? extraMap['defaultValue'])?.toString()
          : null;
      final defVal = defValFromExtra ?? extractInteractionDefaultValue(action.baseUrl);
      final hint = extraMap is Map ? extraMap['hint']?.toString() : null;
      final String? extraImg = extraMap is Map
          ? (extraMap['img'] ?? extraMap['pic'] ?? extraMap['image'])
              ?.toString()
          : null;
      final userInput = await _showInputDialog(
        context,
        title: prompt,
        initialValue: defVal,
        hintText: hint,
        imageUrl: extraImg ?? item.img,
      );
      if (userInput != null) {
        if (!context.mounted) return;
        await _executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: userInput,
          rule: rule,
          item: item,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onReplaceSingleItem: onReplaceSingleItem,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
          onBack: onBack,
          currentItems: currentItems,
        );
      }
      return;
    }

    // 2. select:// 交互协议
    if (action.marker == 'select') {
      final dynamic extraMap = action.extra ?? item.extra;
      final String? promptFromExtra = extraMap is Map
          ? extraMap['title']?.toString()
          : null;
      final prompt = (promptFromExtra != null && promptFromExtra.trim().isNotEmpty)
          ? promptFromExtra.trim()
          : extractInteractionPrompt(action.baseUrl, defaultPrompt: '请选择');
      List<String> options = [];
      if (extraMap is Map && extraMap['options'] is List) {
        options = (extraMap['options'] as List)
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
      if (options.isEmpty) {
        options = _extractSelectOptions(action.baseUrl);
      }
      if (options.isNotEmpty) {
        final result = await _showSelectBottomSheet(context,
            title: prompt, options: options);
        if (result != null) {
          if (!context.mounted) return;
          await _executeScriptAndDispatch(
            context: context,
            code: action.code,
            inputVal: result.value,
            myIndex: result.index,
            rule: rule,
            item: item,
            currentUrl: currentUrl,
            currentHtml: currentHtml,
            onVarChanged: onVarChanged,
            onRefresh: onRefresh,
            onPlayVideo: onPlayVideo,
            onUpdateItems: onUpdateItems,
            onReplaceSingleItem: onReplaceSingleItem,
            onUiAction: onUiAction,
            onForwardSubpage: onForwardSubpage,
            onForwardDetail: onForwardDetail,
            onBack: onBack,
            currentItems: currentItems,
          );
        }
      }
      return;
    }

    // 3. confirm:// 交互协议
    if (action.marker == 'confirm') {
      final dynamic extraMap = action.extra ?? item.extra;
      final String? promptFromExtra = extraMap is Map
          ? (extraMap['title'] ?? extraMap['content'] ?? extraMap['message'])?.toString()
          : null;
      final prompt = (promptFromExtra != null && promptFromExtra.trim().isNotEmpty)
          ? promptFromExtra.trim()
          : extractInteractionPrompt(action.baseUrl,
              defaultPrompt: '是否确认执行该操作？');
      final confirmed = await _showConfirmDialog(context, message: prompt);
      if (confirmed == true) {
        if (!context.mounted) return;
        await _executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: 'ok',
          rule: rule,
          item: item,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onReplaceSingleItem: onReplaceSingleItem,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
          onBack: onBack,
          currentItems: currentItems,
        );
      }
      return;
    }

    // 3.5 @webLazyRule= 真实 WebView 环境脚本求值与媒体嗅探
    if (action.marker == 'webLazyRule') {
      final targetWebUrl = action.baseUrl
          .replaceAll(RegExp(r'#[^#]+#'), '')
          .trim();
      if (targetWebUrl.startsWith('http://') || targetWebUrl.startsWith('https://')) {
        final cancel = Completer<void>();
        final res = await HikerBrowserService.instance.fetchCodeByWebView(
          targetWebUrl,
          {
            'js': action.code,
            'observeMediaRequests': true,
            'allowMediaAutoplay': true,
            'timeout': 15000,
          },
          cancelled: cancel.future,
          fallbackUa: rule.ua,
        );
        final resolved = res.url.trim().isNotEmpty && res.url.trim() != targetWebUrl
            ? res.url.trim()
            : res.html.trim();
        if (resolved.isNotEmpty && context.mounted) {
          await dispatchClick(
            context: context,
            item: item.copyWith(url: resolved),
            rule: rule,
            onVarChanged: onVarChanged,
            onRefresh: onRefresh,
            onPlayVideo: onPlayVideo,
            onUpdateItems: onUpdateItems,
            onReplaceSingleItem: onReplaceSingleItem,
            onUiAction: onUiAction,
            onForwardSubpage: onForwardSubpage,
            onForwardDetail: onForwardDetail,
            currentUrl: currentUrl,
            currentHtml: currentHtml,
          );
          return;
        }
      }
    }

    // 4. 标准 @lazyRule= / @lazy= / @rule= 纯脚本异步求值 (严格对齐 Android 原生 clearLazyTag 规范)
    String effectiveInput =
        (item.input != null && item.input!.trim().isNotEmpty)
            ? item.input!.trim()
            : action.baseUrl;
    effectiveInput = effectiveInput
        .replaceAll(
          RegExp(
            r'#(?:noLoading|noHistory|noRecordHistory|immersiveTheme|noRefresh|gameTheme|fullTheme|autoPage|noPre|readTheme|autoCache|isVideo=true|isVideo)#',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (effectiveInput == 'hiker://empty') {
      effectiveInput = '';
    }

    await _executeScriptAndDispatch(
      context: context,
      code: action.executionCode,
      inputVal: effectiveInput,
      rule: rule,
      item: item,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onUpdateItems: onUpdateItems,
      onReplaceSingleItem: onReplaceSingleItem,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onBack: onBack,
      currentItems: currentItems,
    );
  }

  /// 在 HikerJsEngine 隔离沙箱中执行 JS 代码段，并根据产出结果递归路由
  static Future<void> _executeScriptAndDispatch({
    required BuildContext context,
    required String code,
    required String inputVal,
    int? myIndex,
    required HikerRule rule,
    required RuleItem item,
    required String currentUrl,
    String? currentHtml,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(bool refresh)? onBack,
    List<RuleItem>? currentItems,
  }) async {
    // 弹出轻量 Loading 状态指示 (如果带有 #noLoading# 则静默执行)
    final showLoading = !item.url.toString().contains('#noLoading#');
    BuildContext? dialogCtx;
    Timer? loadingWatchdog;
    void closeLoading() {
      final dialog = dialogCtx;
      dialogCtx = null;
      if (dialog != null &&
          dialog.mounted &&
          ModalRoute.of(dialog)?.isCurrent == true) {
        Navigator.of(dialog).pop();
      }
    }

    if (showLoading && context.mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black26,
        builder: (ctx) {
          dialogCtx = ctx;
          return const Center(
            child: SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          );
        },
      );
      // 3秒看门狗防护：防止模态对话框死锁导致全屏无法操作
      loadingWatchdog = Timer(const Duration(seconds: 3), closeLoading);
    }

    final engine =
        HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 40));
    // 异步微任务解耦 refreshPage，防止在同步回调深处重入刷新引发死锁与未响应
    engine.onRefresh = () {
      Future.microtask(() => onRefresh());
    };
    engine.onVarChanged = onVarChanged;
    engine.onUiAction = onUiAction; // 核心对齐：挂载 UI Action 回调！
    engine.onBack = (refresh) {
      closeLoading();
      if (onBack != null) {
        onBack(refresh);
      } else if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(refresh);
      }
    };

    List<RuleItem> jsResult = [];
    try {
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: 1,
        input: inputVal,
        myIndex: myIndex,
        initialHtml: currentHtml,
        initialPageParams: {
          ...extractPageParams(null, currentUrl),
          ...extractPageParams(item, null),
        },
        initialItems: currentItems,
      );

      jsResult = await engine.executeCode('js:$code', fromAction: true);

      // 脚本返回后立即关闭 Loading 浮层
      loadingWatchdog?.cancel();
      closeLoading();

      // 如果返回了结果条目列表
      if (jsResult.isNotEmpty) {
        // 场景 1：如果返回单项且为指示性或动作 URL
        if (jsResult.length == 1) {
          final firstItem = jsResult.first;
          final targetUrl = (firstItem.url ?? '').trim();
          final targetTitle = firstItem.title.trim();

          // 1.1 Toast 提示
          if (targetTitle.startsWith('toast://') ||
              targetUrl.startsWith('toast://') ||
              targetTitle.startsWith('⚠️')) {
            final toastMsg = targetTitle.startsWith('toast://')
                ? targetTitle.replaceFirst('toast://', '')
                : (targetUrl.startsWith('toast://')
                    ? targetUrl.replaceFirst('toast://', '')
                    : targetTitle);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(toastMsg)),
              );
            }
            if (targetUrl.isNotEmpty &&
                targetUrl != 'hiker://empty' &&
                !targetUrl.startsWith('toast://')) {
              if (!context.mounted) return;
              await dispatchClick(
                context: context,
                item: firstItem,
                rule: rule,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onPlayVideo: onPlayVideo,
                onUpdateItems: onUpdateItems,
                onReplaceSingleItem: onReplaceSingleItem,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
                currentUrl: currentUrl,
                currentHtml: currentHtml,
                currentItems: currentItems,
              );
            }
            return;
          }

          // 1.2 复制指令 copy://
          if (targetUrl.startsWith('copy://')) {
            final textToCopy =
                targetUrl.replaceFirst(RegExp(r'^copy:\/\/'), '');
            await Clipboard.setData(ClipboardData(text: textToCopy));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                    content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
              );
            }
            return;
          }

          // 规则结果和原始点击使用相同的导航分流。
          if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty') {
            final media = HikerActionParser.parseMediaNavigation(targetUrl);
            final shouldInherit = media != null ||
                targetTitle.isEmpty ||
                targetTitle == targetUrl ||
                targetTitle.startsWith(RegExp(r'^(?:[\[{]|\w+://)'));
            final resultItem = shouldInherit
                ? firstItem.copyWith(
                    title: (targetTitle.isNotEmpty &&
                            targetTitle != targetUrl &&
                            !targetTitle.startsWith(RegExp(r'^(?:[\[{]|\w+://)')))
                        ? targetTitle
                        : item.title,
                    img: firstItem.img ?? item.img,
                    colType: firstItem.colType == ArticleColType.text1
                        ? item.colType
                        : firstItem.colType,
                    extra: {
                      ...item.extra,
                      ...firstItem.extra,
                    },
                  )
                : firstItem;
            if (context.mounted) {
              await dispatchClick(
                context: context,
                item: resultItem,
                rule: rule,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onPlayVideo: onPlayVideo,
                onUpdateItems: onUpdateItems,
                onReplaceSingleItem: onReplaceSingleItem,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
                currentUrl: currentUrl,
                currentHtml: currentHtml,
                currentItems: currentItems,
              );
            }
            return;
          }
        }

        // 场景 1.5：富文本/简介卡片点击展开，仅原地替换当前条目，严禁清空整个详情页
        if (jsResult.length == 1 &&
            (item.colType == ArticleColType.richText ||
                item.colType == ArticleColType.longText) &&
            (jsResult.first.colType == ArticleColType.richText ||
                jsResult.first.colType == ArticleColType.longText ||
                jsResult.first.colType == ArticleColType.text1 ||
                jsResult.first.colType == ArticleColType.textCenter1)) {
          final expanded = jsResult.first;
          final cleanExpandedTitle =
              HikerRichText.getPlainText(expanded.title).trim();
          if (cleanExpandedTitle.isEmpty ||
              cleanExpandedTitle == 'immersiveTheme') {
            return;
          }
          if (onReplaceSingleItem != null) {
            onReplaceSingleItem(
              item,
              expanded.copyWith(colType: item.colType),
            );
            return;
          }
        }

        // 场景 2：返回了多项数据或普通条目列表 (如分类筛选计算结果 setResult(items))
        if (onUpdateItems != null) {
          onUpdateItems(jsResult);
          return;
        } else if (context.mounted) {
          final targetTitle = item.title.isNotEmpty ? item.title : '页面内容';
          final subFuture = Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => SubpagePage(
                rule: rule,
                subpagePath: targetTitle,
                initialTitle: targetTitle,
                targetUrl: item.url ?? currentUrl,
                inlineRule:
                    'setResult(${jsonEncode(jsResult.map((e) => e.toJson()).toList())});',
                parentItem: item,
                parentHtml: currentHtml,
              ),
            ),
          );
          subFuture.then((didRefresh) {
            if (didRefresh == true) onRefresh();
          });
          return;
        }
      }

      // 若脚本已成功产出结果，前面分支均已完成分流派发，严禁继续执行破坏性的兜底刷新覆盖
      if (jsResult.isNotEmpty) {
        return;
      }

      // 若脚本产生并派发了 UI Action (如通过 addItemBefore/updateItem 增量修改)，且无全量替换要求，则不触发破坏性的 onRefresh
      if (engine.collectedUiActions.isNotEmpty) {
        return;
      }

      await Future.delayed(const Duration(milliseconds: 80));
      // 兜底刷新当前页面视图
      onRefresh();
    } catch (e) {
      closeLoading();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('脚本执行异常: $e')),
        );
      }
    } finally {
      loadingWatchdog?.cancel();
      closeLoading();
      engine.dispose();
    }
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
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    switch (nav.kind) {
      case HikerNavKind.toast:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(nav.url), duration: const Duration(seconds: 2)),
        );
        break;

      case HikerNavKind.copy:
        final textToCopy = nav.url.replaceFirst(RegExp(r'^copy:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToCopy));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.share:
        final textToShare = nav.url.replaceFirst(RegExp(r'^share:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToShare));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('已复制分享内容: $textToShare'),
                duration: const Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.pics:
        final picList = nav.picUrls ??
            nav.url
                .replaceFirst(RegExp(r'^pics:\/\/'), '')
                .split('&&')
                .where((s) => s.trim().isNotEmpty)
                .toList();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: item.title.isNotEmpty ? item.title : '图集阅览',
              episodeTitle: '多图浏览',
              images: picList,
              rule: rule,
              detailUrl: nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.video:
      case HikerNavKind.audio:
        var finalNav = nav;
        final rawItemUrl = (item.url ?? '').toLowerCase();
        if (nav.kind == HikerNavKind.video &&
            rawItemUrl.contains('#isvideo=true#') &&
            _needsHeadlessSniffing(nav.url)) {
          final parsed = HikerActionParser.extractUrlAndHeaders(nav.url);
          final sniffed = await HikerBrowserService.instance.sniffMediaUrl(
            targetUrl: parsed.url,
            headers: parsed.headers,
            cancelled: Completer<void>().future,
          );
          if (sniffed != null && sniffed.url.trim().isNotEmpty) {
            final headerSuffix = sniffed.headers.isEmpty
                ? ''
                : ';{${sniffed.headers.entries.map((e) => '${e.key}@${e.value}').join('&&')}}';
            finalNav = HikerNavigation(
              kind: HikerNavKind.video,
              url: '${sniffed.url.trim()}$headerSuffix',
            );
          }
        }
        if (!context.mounted) break;
        HikerMediaRouter.open(
          context,
          finalNav,
          title: item.title,
          coverUrl: item.img,
          ruleTitle: rule.title,
          detailUrl: currentUrl,
          onVideo: (url, title) => onPlayVideo(url, title),
        );
        break;

      case HikerNavKind.novel:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => NovelReaderPage(
              bookTitle: item.title,
              chapterTitle: '正文阅读',
              initialContent: item.desc ?? '正在载入内容...',
              chapters: [
                {
                  'title': item.title,
                  'url': nav.rawUrl ?? nav.url,
                  'extra': item.extra
                },
              ],
              rule: rule,
              detailUrl: currentUrl ?? nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.txt:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TxtReaderPage(
              title: item.title,
              url: nav.url.startsWith('http') ? nav.url : null,
              filePath: !nav.url.startsWith('http') ? nav.url : null,
              initialText: item.desc,
            ),
          ),
        );
        break;

      case HikerNavKind.comic:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: item.title,
              episodeTitle: '图集阅览',
              images: item.img != null ? [item.img!] : [],
              episodes: [
                {
                  'title': item.title,
                  'url': nav.rawUrl ?? nav.url,
                  'extra': item.extra
                },
              ],
              rule: rule,
              detailUrl: currentUrl ?? nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.webview:
      case HikerNavKind.browser:
        HikerBrowserService.instance.openInAppBrowser(
          context,
          url: nav.url,
          title: item.title.isNotEmpty ? item.title : '网页浏览',
          onMediaDetected: (stream) => HikerMediaRouter.openDetected(
            context,
            stream,
            title: item.title,
            rule: rule,
            detailUrl: nav.url,
            onVideo: (url, title) => onPlayVideo(url, title),
          ),
        );
        break;

      case HikerNavKind.captcha:
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: nav.url,
          ruleTitle: rule.title,
          ua: rule.ua,
          onVerified: onRefresh,
        );
        break;

      case HikerNavKind.page:
        // 1. 核心支持：hiker://page/fypage 当前主页就地状态更新与分类切换
        if (nav.url.startsWith('hiker://page/fypage')) {
          try {
            final uri = Uri.parse(
                nav.url.replaceFirst('hiker://page/fypage', 'http://dummy'));
            if (uri.queryParameters.containsKey('tab')) {
              onVarChanged('navtitle', uri.queryParameters['tab']!);
            }
            if (uri.queryParameters.containsKey('c')) {
              onVarChanged('homeCat', uri.queryParameters['c']!);
            }
          } catch (_) {}
          onRefresh();
          return;
        }

        // 2. 原生子页面体系：hiker://page/{path} 提取对应子页面（严密剥离参数与 # 标签）
        final path = nav.url
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')[0]
            .split('#')[0]
            .trim();

        // 优先在当前主视口转发 (In-Viewport Forwarding)
        if (onForwardSubpage != null) {
          onForwardSubpage(item, path, nav.url);
          return;
        }

        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SubpagePage(
              rule: rule,
              subpagePath: path,
              initialTitle: item.title.isNotEmpty ? item.title : null,
              targetUrl: nav.url,
              parentItem: item,
              parentHtml: currentHtml,
            ),
          ),
        );
        break;

      case HikerNavKind.back:
        Navigator.maybePop(context);
        break;

      case HikerNavKind.search:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SearchPage(
              initialKeyword: nav.keyword,
            ),
          ),
        );
        break;

      case HikerNavKind.download:
        final downloadUrl = nav.url.trim();
        if (downloadUrl.isNotEmpty) {
          final taskId = '${rule.id}_${downloadUrl.hashCode}';
          final title = HikerRichText.getPlainText(item.title).trim();
          await DownloadService.instance.enqueueTask(
            id: taskId,
            ruleTitle: rule.title,
            seriesTitle: rule.title,
            episodeTitle: title.isNotEmpty ? title : '离线任务',
            videoUrl: downloadUrl,
          );
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('已加入下载队列: ${title.isNotEmpty ? title : downloadUrl}'),
                action: SnackBarAction(
                  label: '查看',
                  onPressed: () {
                    if (context.mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const DownloadsPage()),
                      );
                    }
                  },
                ),
              ),
            );
          }
        }
        break;

      case HikerNavKind.editFile:
      case HikerNavKind.openFile:
        final targetPath = (nav.filePath ?? nav.url).trim();
        if (targetPath.isNotEmpty && context.mounted) {
          final saved = await HikerFileEditorDialog.show(
            context,
            filePath: targetPath,
            ruleTitle: rule.title,
            readOnly: nav.kind == HikerNavKind.openFile,
          );
          if (saved) onRefresh();
        }
        break;

      case HikerNavKind.collection:
        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const FavoritesHistoryPage()),
          );
        }
        break;

      case HikerNavKind.filter:
        final filterVal = (nav.filterValue ?? '').trim();
        final filterKind = (nav.filterKind ?? 'fyclass').trim();
        if (filterKind.isNotEmpty) {
          onVarChanged('${rule.title}@$filterKind', filterVal);
        }
        if (onSwitchRule != null && filterVal.isNotEmpty) {
          onSwitchRule(rule.title, filterVal);
        } else {
          onRefresh();
        }
        break;

      case HikerNavKind.magnet:
        final magnetUrl = nav.url.trim();
        if (magnetUrl.isNotEmpty) {
          final title = HikerRichText.getPlainText(item.title).trim();
          onPlayVideo(magnetUrl, title.isNotEmpty ? title : '磁力云播');
        }
        break;

      case HikerNavKind.rule:
      case HikerNavKind.rulePayload:
      case HikerNavKind.ruleToken:
        final targetRuleTitle = nav.ruleTitle ?? '';
        if (targetRuleTitle.isNotEmpty) {
          if (onSwitchRule != null) {
            onSwitchRule(targetRuleTitle, nav.filterValue);
          } else {
            AppDatabase.instance.getRuleByTitle(targetRuleTitle).then((target) {
              if (target != null && context.mounted) {
                AppDatabase.instance.setActiveRuleId(target.id);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已切换至规则: ${target.title}')),
                );
                onRefresh();
              }
            });
          }
        }
        break;

      case HikerNavKind.unknown:
      default:
        // 核心防御 1：输入框组件与纯非影视占位条目决不可进入详情页
        if (item.colType == ArticleColType.input ||
            item.colType == ArticleColType.blankBlock ||
            item.colType == ArticleColType.line ||
            item.colType == ArticleColType.lineBlank) {
          debugPrint(
              '[HikerAction] 忽略组件型条目的未知导航跳转: ${item.colType} -> ${nav.url}');
          return;
        }

        // 核心防御 2：若 URL 本身为纯 JS 脚本片段或空值，坚决阻断进入详情页
        final cleanNavUrl = nav.url.trim();
        final looksLikeJs = cleanNavUrl.startsWith('(') ||
            cleanNavUrl.startsWith('js:') ||
            cleanNavUrl.startsWith('.js:') ||
            cleanNavUrl.contains('\n') ||
            RegExp(r'^(?:function|async\s+function|var|let|const|return|putMyVar|clearMyVar|refreshPage)\b')
                .hasMatch(cleanNavUrl);
        final hasDetailRule =
            rule.hasDetailRule || (item.url?.contains('##') ?? false);
        if (_isNoOpEmptyUrl(cleanNavUrl) ||
            (cleanNavUrl.startsWith('hiker://') && !hasDetailRule) ||
            looksLikeJs) {
          debugPrint('[HikerAction] 拦截纯 JS 或非详情页 URL 进入详情页: $cleanNavUrl');
          return;
        }

        final isWebpageCol = item.colType == ArticleColType.x5WebviewSingle;
        final isHttpUrl =
            nav.url.startsWith('http://') || nav.url.startsWith('https://');

        // A. 明确属于网页型小程序或非影视纯网页：启动内置多功能浏览器容器，杜绝生硬套用影视详情壳
        if (isWebpageCol || (isHttpUrl && !hasDetailRule)) {
          HikerBrowserService.instance.openInAppBrowser(
            context,
            url: nav.url,
            title: item.title.isNotEmpty ? item.title : '网页应用',
            onMediaDetected: (stream) => HikerMediaRouter.openDetected(
              context,
              stream,
              title: item.title,
              rule: rule,
              detailUrl: nav.url,
              onVideo: (url, title) => onPlayVideo(url, title),
            ),
          );
          return;
        }

        // B. 真正的影视二级详情页：优先主视口转发 (In-Viewport Forwarding)
        String detailTargetUrl = nav.url;
        String? detailInlineRule;
        if (detailTargetUrl.contains('@rule=')) {
          final parts = detailTargetUrl.split('@rule=');
          detailTargetUrl = parts[0].trim();
          detailInlineRule = parts.sublist(1).join('@rule=').trim();
        }

        if (onForwardDetail != null) {
          await onForwardDetail(item, detailTargetUrl, inlineRule: detailInlineRule);
          return;
        }

        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DetailPage(
                rule: rule,
                item: item,
                targetUrl: detailTargetUrl,
                inlineRule: detailInlineRule,
              ),
            ),
          );
        }
        break;
    }
  }

  // =========================================================================
  // --- 交互式弹窗辅助实现 (Dialogs & BottomSheets) ---
  // =========================================================================

  static String extractInteractionPrompt(String baseUrl,
      {required String defaultPrompt}) {
    try {
      final clean =
          baseUrl.replaceFirst(RegExp(r'^(?:input|select|confirm):\/\/'), '').trim();
      if (clean.startsWith('{')) {
        return defaultPrompt;
      }
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      String dec = promptPart;
      try {
        dec = Uri.decodeComponent(promptPart);
      } catch (_) {
        dec = promptPart;
      }
      dec = dec.trim();
      if (dec.startsWith('{')) {
        return defaultPrompt;
      }
      return dec.isNotEmpty ? dec : defaultPrompt;
    } catch (_) {
      return defaultPrompt;
    }
  }

  static String extractInteractionDefaultValue(String baseUrl, {Map<String, dynamic>? extra}) {
    if (extra != null) {
      final v = (extra['value'] ?? extra['defaultValue'])?.toString();
      if (v != null && v.isNotEmpty) return v;
    }
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return '';
      final valPart = baseUrl.substring(queryIdx + 1);
      String dec = valPart;
      try {
        dec = Uri.decodeComponent(valPart);
      } catch (_) {
        dec = valPart;
      }
      return dec.trim();
    } catch (_) {
      return '';
    }
  }

  static List<String> _extractSelectOptions(String baseUrl) {
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return [];
      final optsPart = baseUrl.substring(queryIdx + 1);
      final decodedOpts = Uri.decodeComponent(optsPart);
      return decodedOpts.split(',').where((s) => s.trim().isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> _showInputDialog(
    BuildContext context, {
    required String title,
    String initialValue = '',
    String? hintText,
    String? imageUrl,
  }) async {
    final textController = TextEditingController(text: initialValue);
    return await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(title,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (imageUrl != null && imageUrl.trim().isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      color: Colors.black12,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      alignment: Alignment.center,
                      child: HikerImage(
                        imageUrl: imageUrl.trim(),
                        height: 54,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: textController,
                  autofocus: true,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: (hintText != null && hintText.trim().isNotEmpty)
                        ? hintText.trim()
                        : '请输入...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(textController.text.trim()),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  static Future<HikerSelectResult?> _showSelectBottomSheet(
    BuildContext context, {
    required String title,
    required List<String> options,
  }) async {
    return HikerSelectDialog.show(
      context,
      title: title,
      options: options,
    );
  }

  static Future<bool?> _showConfirmDialog(
    BuildContext context, {
    required String message,
  }) async {
    return await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('提示',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认'),
            ),
          ],
        );
      },
    );
  }
}
