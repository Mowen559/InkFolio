import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../player/audio_service.dart';
import '../engine/js_engine.dart';
import '../engine/hiker_ui_actions.dart';
import 'hiker_action_parser.dart';
import '../../presentation/pages/subpage_page.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/novel_reader_page.dart';
import '../../presentation/pages/txt_reader_page.dart';
import '../../presentation/pages/comic_reader_page.dart';
import '../../presentation/pages/audio_stage_page.dart';
import '../../presentation/pages/search_page.dart';
import '../database/app_database.dart';
import '../../presentation/components/hiker_rich_text.dart';
import '../../presentation/components/hiker_image.dart';
import '../../presentation/components/hiker_select_dialog.dart';

/// 海阔选择弹窗结果模型
class HikerSelectResult {
  final String value;
  final int index;
  const HikerSelectResult({required this.value, required this.index});
}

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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (_isNoOpEmptyUrl(rawUrl)) return;

    // A-1. 智能安全验证盾与人机质询拦截 (Cloudflare 5s / DDoS-Guard / WAF / captcha://)
    final isCaptchaItem = item.extra['isCaptchaShield'] == true ||
        item.extra['captchaUrl'] != null ||
        rawUrl.startsWith('captcha://') ||
        rawUrl.startsWith('challenge://') ||
        (RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false).hasMatch(item.title) &&
            (rawUrl.startsWith('http://') || rawUrl.startsWith('https://') || rawUrl.startsWith('captcha://') || rawUrl.startsWith('challenge://')));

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
    final ruleNav = HikerActionParser.parseRuleAction(rawUrl);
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
    final scriptAction = HikerActionParser.parseScriptAction(rawUrl);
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
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
      );
      return;
    }

    // B. 解析为标准导航动作 (如 toast://, copy://, share://, pics://, hiker://page, video:// 等)
    final nav = HikerActionParser.parseNavigation(rawUrl);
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
      currentHtml: currentHtml,
    );
  }

  /// 判断链接是否属于多媒体/音视频直链
  static bool isMediaUrl(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty ||
        url.startsWith('javascript:') ||
        url.startsWith('js:') ||
        url.startsWith('.js:') ||
        url.startsWith('hiker://page') ||
        url.startsWith('web://') ||
        url.startsWith('input://') ||
        url.startsWith('select://') ||
        url.startsWith('confirm://') ||
        url.startsWith('toast://') ||
        url.startsWith('copy://')) {
      return false;
    }
    if (url.contains('#isVideo=true#') ||
        url.startsWith('video://') ||
        url.startsWith('hiker://video')) {
      return true;
    }
    if ((url.startsWith('{') || url.startsWith('[')) &&
        HikerActionParser.parsePlaybackPayload(url).isNotEmpty) {
      return true;
    }
    // 剥离可能附加的海阔 Header (如 ;{User-Agent@...} 或 query)
    final pureUrl = url.split(';')[0].split('?')[0].toLowerCase();
    return pureUrl.endsWith('.m3u8') ||
        pureUrl.endsWith('.mp4') ||
        pureUrl.endsWith('.flv') ||
        pureUrl.endsWith('.mkv') ||
        pureUrl.endsWith('.ts') ||
        pureUrl.endsWith('.mp3') ||
        pureUrl.endsWith('.m4a') ||
        pureUrl.endsWith('.aac') ||
        pureUrl.endsWith('.wav');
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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    String? currentUrl,
    String? currentHtml,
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
        cleanTargetUrl.contains('/detail/') ||
        cleanTargetUrl.contains('/show/') ||
        cleanTargetUrl.contains('/bangumi/');

    if (isMovieType || looksLikeDetailUrl) {
      if (onForwardDetail != null) {
        onForwardDetail(item, cleanTargetUrl, inlineRule: inlineRule);
        return;
      }
      if (context.mounted) {
        Navigator.of(context).push(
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
      onForwardSubpage(item, subpagePath, cleanTargetUrl, inlineRule: inlineRule);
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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    required String currentUrl,
    String? currentHtml,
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
      );
      return;
    }

    // 1. input:// 交互协议
    if (action.marker == 'input') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '请输入内容');
      final defVal = _extractInteractionDefaultValue(action.baseUrl);
      final dynamic extraMap = action.extra ?? item.extra;
      final String? extraImg = extraMap is Map ? (extraMap['img'] ?? extraMap['pic'] ?? extraMap['image'])?.toString() : null;
      final userInput = await _showInputDialog(
        context,
        title: prompt,
        initialValue: defVal,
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
        );
      }
      return;
    }

    // 2. select:// 交互协议
    if (action.marker == 'select') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '请选择');
      final options = _extractSelectOptions(action.baseUrl);
      if (options.isNotEmpty) {
        final result = await _showSelectBottomSheet(context, title: prompt, options: options);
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
          );
        }
      }
      return;
    }

    // 3. confirm:// 交互协议
    if (action.marker == 'confirm') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '是否确认执行该操作？');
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
        );
      }
      return;
    }

    // 4. 标准 @lazyRule= / @lazy= / @rule= 纯脚本异步求值 (严格对齐 Android 原生 clearLazyTag 规范)
    String effectiveInput = (item.input != null && item.input!.trim().isNotEmpty)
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
      code: action.code,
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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
  }) async {
    // 弹出轻量 Loading 状态指示 (如果带有 #noLoading# 则静默执行)
    final showLoading = !item.url.toString().contains('#noLoading#');
    BuildContext? dialogCtx;
    Timer? loadingWatchdog;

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
      loadingWatchdog = Timer(const Duration(milliseconds: 3000), () {
        if (dialogCtx != null && dialogCtx!.mounted) {
          Navigator.of(dialogCtx!).pop();
          dialogCtx = null;
        }
      });
    }

    final engine = HikerJsEngine(rule: rule);
    // 异步微任务解耦 refreshPage，防止在同步回调深处重入刷新引发死锁与未响应
    engine.onRefresh = () {
      Future.microtask(() => onRefresh());
    };
    engine.onVarChanged = onVarChanged;
    engine.onUiAction = onUiAction; // 核心对齐：挂载 UI Action 回调！
    engine.onBack = (refresh) {
      if (context.mounted && Navigator.of(context).canPop()) {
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
        initialPageParams: item.extra.isNotEmpty ? item.extra : null,
      );

      jsResult = await engine.executeCode('js:$code').timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          debugPrint('[HikerActionDispatcher] 脚本执行超过 4 秒安全时限，看门狗自动中断防卡死');
          return <RuleItem>[];
        },
      );

      // 脚本返回后立即关闭 Loading 浮层
      loadingWatchdog?.cancel();
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
        dialogCtx = null;
      }

    // 如果返回了结果条目列表
    if (jsResult.isNotEmpty) {
      // 场景 1：如果返回单项且为指示性或动作 URL
      if (jsResult.length == 1) {
        final firstItem = jsResult.first;
        final targetUrl = (firstItem.url ?? '').trim();

        final targetTitle = firstItem.title.trim();

        // 1.1 Toast 提示
        if (targetTitle.startsWith('toast://') || targetUrl.startsWith('toast://') || targetTitle.startsWith('⚠️')) {
            final toastMsg = targetTitle.startsWith('toast://')
                ? targetTitle.replaceFirst('toast://', '')
                : (targetUrl.startsWith('toast://') ? targetUrl.replaceFirst('toast://', '') : targetTitle);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(toastMsg)),
              );
            }
            if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty' && !targetUrl.startsWith('toast://')) {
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
              );
            }
            return;
          }

          // 1.2 复制指令 copy://
          if (targetUrl.startsWith('copy://')) {
            final textToCopy = targetUrl.replaceFirst(RegExp(r'^copy:\/\/'), '');
            await Clipboard.setData(ClipboardData(text: textToCopy));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
              );
            }
            return;
          }

          // 1.3 视频/多媒体播放直链 (全格式与带 Header 兼容)
          if (isMediaUrl(targetUrl)) {
            String play = targetUrl.replaceFirst('video://', '').replaceAll('#isVideo=true#', '').trim();
            if (play.startsWith('hiker://video')) {
              final u = Uri.tryParse(play.startsWith('http') ? play : 'http://mock$play');
              play = u?.queryParameters['url'] ?? play.replaceFirst('hiker://video', '');
            }

            // 核心防呆：若剥离 video:// 后是一个普通网页地址 (.html / .htm / /qkwplay/ 等)，且无真实流媒体直链特征
            final lowerPlay = play.toLowerCase().split('?')[0].split(';')[0];
            final bool isWebPage = (lowerPlay.endsWith('.html') || lowerPlay.endsWith('.htm') || lowerPlay.contains('/qkwplay/')) &&
                !play.contains('.m3u8') && !play.contains('.mp4') && !play.contains('#isVideo=true#');
            if (isWebPage) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('⚠️ 该线路当前集数源站暂未解析出流媒体直链，请切换其他线路播放（推荐【全看秒播源】、【超清源】等）'),
                    duration: Duration(seconds: 4),
                  ),
                );
              }
              return;
            }

            final rawFirstTitle = firstItem.title.trim();
            final looksLikeRawUrl = rawFirstTitle.isEmpty ||
                rawFirstTitle == targetUrl ||
                rawFirstTitle.startsWith('{') ||
                rawFirstTitle.startsWith('[') ||
                rawFirstTitle.startsWith('http://') ||
                rawFirstTitle.startsWith('https://') ||
                rawFirstTitle.startsWith('file://') ||
                rawFirstTitle.startsWith('video://') ||
                rawFirstTitle.startsWith('hiker://');
            final displayTitle = looksLikeRawUrl ? item.title : rawFirstTitle;
            onPlayVideo(play, displayTitle);
            return;
          }

          // 1.4 常规有效 URL 指令 (完整递归向下派发并保持视口流转)
          if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty') {
            if (context.mounted) {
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
              );
            }
            return;
          }
        }

        // 场景 1.5：富文本/简介卡片点击展开，仅原地替换当前条目，严禁清空整个详情页
        if (jsResult.length == 1 &&
            (item.colType == ArticleColType.richText || item.colType == ArticleColType.longText) &&
            (jsResult.first.colType == ArticleColType.richText ||
                jsResult.first.colType == ArticleColType.longText ||
                jsResult.first.colType == ArticleColType.text1 ||
                jsResult.first.colType == ArticleColType.textCenter1)) {
          final expanded = jsResult.first;
          final cleanExpandedTitle = HikerRichText.getPlainText(expanded.title).trim();
          if (cleanExpandedTitle.isEmpty || cleanExpandedTitle == 'immersiveTheme') {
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
                inlineRule: 'setResult(${jsonEncode(jsResult.map((e) => e.toJson()).toList())});',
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

      // 若脚本产生并派发了 UI Action (如通过 addItemBefore/updateItem 增量修改)，且无全量替换要求，则不触发破坏性的 onRefresh
      if (engine.collectedUiActions.isNotEmpty) {
        return;
      }

      await Future.delayed(const Duration(milliseconds: 80));
      // 兜底刷新当前页面视图
      onRefresh();
    } catch (e) {
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('脚本执行异常: $e')),
        );
      }
    } finally {
      loadingWatchdog?.cancel();
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
        dialogCtx = null;
      }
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
    void Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    void Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentHtml,
  }) async {
    switch (nav.kind) {
      case HikerNavKind.toast:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(nav.url), duration: const Duration(seconds: 2)),
        );
        break;

      case HikerNavKind.copy:
        final textToCopy = nav.url.replaceFirst(RegExp(r'^copy:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToCopy));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.share:
        final textToShare = nav.url.replaceFirst(RegExp(r'^share:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToShare));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已复制分享内容: $textToShare'), duration: const Duration(seconds: 2)),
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
        onPlayVideo(nav.url, item.title);
        break;

      case HikerNavKind.audio:
        AudioService.instance.playTrack(
          AudioTrack(
            id: nav.url,
            title: item.title,
            artist: rule.title,
            url: nav.url,
            coverUrl: item.img,
            ruleTitle: rule.title,
          ),
        );
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const AudioStagePage(),
            fullscreenDialog: true,
          ),
        );
        break;

      case HikerNavKind.novel:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => NovelReaderPage(
              bookTitle: item.title,
              chapterTitle: '正文阅读',
              initialContent: item.desc ?? '正在载入内容...',
              rule: rule,
              detailUrl: nav.url,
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
              rule: rule,
              detailUrl: nav.url,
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
          onMediaDetected: (stream) => onPlayVideo(stream, item.title),
        );
        break;

      case HikerNavKind.captcha:
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: nav.url,
          ruleTitle: rule.title,
          onVerified: onRefresh,
        );
        break;

      case HikerNavKind.page:
        // 1. 核心支持：hiker://page/fypage 当前主页就地状态更新与分类切换
        if (nav.url.startsWith('hiker://page/fypage')) {
          try {
            final uri = Uri.parse(nav.url.replaceFirst('hiker://page/fypage', 'http://dummy'));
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
          debugPrint('[HikerAction] 忽略组件型条目的未知导航跳转: ${item.colType} -> ${nav.url}');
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
        if (_isNoOpEmptyUrl(cleanNavUrl) || cleanNavUrl.startsWith('hiker://') || looksLikeJs) {
          debugPrint('[HikerAction] 拦截纯 JS 或非详情页 URL 进入详情页: $cleanNavUrl');
          return;
        }

        final isWebpageCol = item.colType == ArticleColType.x5WebviewSingle;
        final isHttpUrl = nav.url.startsWith('http://') || nav.url.startsWith('https://');
        final hasDetailRule = rule.hasDetailRule || (item.url?.contains('##') ?? false);

        // A. 明确属于网页型小程序或非影视纯网页：启动内置多功能浏览器容器，杜绝生硬套用影视详情壳
        if (isWebpageCol || (isHttpUrl && !hasDetailRule)) {
          HikerBrowserService.instance.openInAppBrowser(
            context,
            url: nav.url,
            title: item.title.isNotEmpty ? item.title : '网页应用',
            onMediaDetected: (stream) => onPlayVideo(stream, item.title),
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
          onForwardDetail(item, detailTargetUrl, inlineRule: detailInlineRule);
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

  static String _extractInteractionPrompt(String baseUrl, {required String defaultPrompt}) {
    try {
      final clean = baseUrl.replaceFirst(RegExp(r'^(?:input|select|confirm):\/\/'), '');
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      String dec = promptPart;
      try {
        dec = Uri.decodeComponent(promptPart);
      } catch (_) {
        dec = promptPart;
      }
      dec = dec.trim();
      return dec.isNotEmpty ? dec : defaultPrompt;
    } catch (_) {
      return defaultPrompt;
    }
  }

  static String _extractInteractionDefaultValue(String baseUrl) {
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
    String? imageUrl,
  }) async {
    final textController = TextEditingController(text: initialValue);
    return await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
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
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '请输入...',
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
              onPressed: () => Navigator.of(ctx).pop(textController.text.trim()),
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
          title: const Text('提示', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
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
