import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/hiker_ui_actions.dart';
import 'action/action_loading_overlay.dart';
import 'action/action_script_result_dispatcher.dart';
import 'action_dialog_helper.dart';
import 'action_models.dart';

typedef ActionClickDispatcher = Future<void> Function({
  required BuildContext context,
  required RuleItem item,
  required HikerRule rule,
  required Function(String key, String value) onVarChanged,
  required FutureOr<void> Function() onRefresh,
  required Function(String videoUrl, String title) onPlayVideo,
  void Function(bool refresh)? onBack,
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
  List<RuleItem>? currentItems,
});

typedef ActionRuleNavHandler = Future<void> Function({
  required BuildContext context,
  required HikerRuleNavAction action,
  required RuleItem item,
  required HikerRule rule,
  required Function(String key, String value) onVarChanged,
  required FutureOr<void> Function() onRefresh,
  required Function(String videoUrl, String title) onPlayVideo,
  void Function(bool refresh)? onBack,
  Function(List<RuleItem> items)? onUpdateItems,
  Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
  Function(HikerUiAction action)? onUiAction,
  Future<void> Function(RuleItem item, String path, String targetUrl,
          {String? inlineRule})?
      onForwardSubpage,
  Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
      onForwardDetail,
  String? currentUrl,
  String? currentHtml,
  List<RuleItem>? currentItems,
});

typedef PageParamsExtractor = Map<String, dynamic> Function(
  RuleItem? item,
  String? targetUrl, [
  Map<String, dynamic>? inheritedParams,
]);

/// 动作路由脚本求值与交互协议处理器 (ActionScriptHandler)
/// 负责 @lazyRule、@lazy、@rule、input://、select://、confirm:// 等动态脚本调度
class ActionScriptHandler {
  /// 处理脚本求值与交互协议
  static Future<void> handleScriptAction({
    required BuildContext context,
    required HikerScriptAction action,
    required RuleItem item,
    required HikerRule rule,
    required ActionClickDispatcher dispatchClick,
    required ActionRuleNavHandler handleRuleNavAction,
    required PageParamsExtractor extractPageParams,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    required String currentUrl,
    String? currentHtml,
    List<RuleItem>? currentItems,
  }) async {
    // 0. @rule= 动态二级子页面协议
    if (action.marker == 'rule') {
      await handleRuleNavAction(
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
        onBack: onBack,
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
      final prompt = ActionDialogHelper.extractInteractionPrompt(
        action.baseUrl,
        defaultPrompt: '请输入内容',
      );
      final defVal =
          ActionDialogHelper.extractInteractionDefaultValue(action.baseUrl);
      final dynamic extraMap = action.extra ?? item.extra;
      final String? extraImg = extraMap is Map
          ? (extraMap['img'] ?? extraMap['pic'] ?? extraMap['image'])
              ?.toString()
          : null;
      final userInput = await ActionDialogHelper.showInputDialog(
        context,
        title: prompt,
        initialValue: defVal,
        imageUrl: extraImg ?? item.img,
      );
      if (userInput != null) {
        if (!context.mounted) return;
        await executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: userInput,
          rule: rule,
          item: item,
          currentUrl: currentUrl,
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
          currentItems: currentItems,
        );
      }
      return;
    }

    // 2. select:// 交互协议
    if (action.marker == 'select') {
      final prompt = ActionDialogHelper.extractInteractionPrompt(
        action.baseUrl,
        defaultPrompt: '请选择',
      );
      final options = ActionDialogHelper.extractSelectOptions(action.baseUrl);
      if (options.isNotEmpty) {
        final result = await ActionDialogHelper.showSelectBottomSheet(
          context,
          title: prompt,
          options: options,
        );
        if (result != null) {
          if (!context.mounted) return;
          await executeScriptAndDispatch(
            context: context,
            code: action.code,
            inputVal: result.value,
            myIndex: result.index,
            rule: rule,
            item: item,
            currentUrl: currentUrl,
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
            currentItems: currentItems,
          );
        }
      }
      return;
    }

    // 3. confirm:// 交互协议
    if (action.marker == 'confirm') {
      final prompt = ActionDialogHelper.extractInteractionPrompt(
        action.baseUrl,
        defaultPrompt: '是否确认执行该操作？',
      );
      final confirmed =
          await ActionDialogHelper.showConfirmDialog(context, message: prompt);
      if (confirmed == true) {
        if (!context.mounted) return;
        await executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: 'ok',
          rule: rule,
          item: item,
          currentUrl: currentUrl,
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
          currentItems: currentItems,
        );
      }
      return;
    }

    // 4. 标准 @lazyRule= / @lazy= / @rule= 纯脚本异步求值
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

    // 🌟 核心对齐：对于 @lazyRule / @rule 脚本求值，条目沙箱 MY_URL 必须优先指向该条目自身 baseUrl
    final String rawBaseUrl = (action.baseUrl.isNotEmpty &&
            action.baseUrl != 'hiker://empty' &&
            !action.baseUrl.startsWith('select://') &&
            !action.baseUrl.startsWith('input://') &&
            !action.baseUrl.startsWith('confirm://'))
        ? action.baseUrl
        : currentUrl;

    // 剥离 # 锚点（确保 MY_URL 是纯净的网络资源 URL）
    String cleanCurrentUrl = rawBaseUrl;
    if (cleanCurrentUrl.contains('#') && !cleanCurrentUrl.contains('#/')) {
      cleanCurrentUrl = cleanCurrentUrl.split('#')[0].trim();
    }

    // 🌟 核心隔离：若当前执行条目的目标 URL 与父页面 URL 不同，
    // 严禁透传父页面的预取 HTML（currentHtml），防止条目 fetch(MY_URL) 误拿父页面的分类/列表 HTML 导致属性未定义崩溃
    final String? effectiveHtml = (cleanCurrentUrl != currentUrl) ? null : currentHtml;

    await executeScriptAndDispatch(
      context: context,
      code: action.executionCode,
      inputVal: effectiveInput,
      rule: rule,
      item: item,
      currentUrl: cleanCurrentUrl,
      currentHtml: effectiveHtml,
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
      currentItems: currentItems,
    );
  }

  /// 在 HikerIsolateRunner 隔离沙箱中执行 JS 代码段，并根据产出结果递归路由
  static Future<void> executeScriptAndDispatch({
    required BuildContext context,
    required String code,
    required String inputVal,
    int? myIndex,
    required HikerRule rule,
    required RuleItem item,
    required String currentUrl,
    String? currentHtml,
    required ActionClickDispatcher dispatchClick,
    required PageParamsExtractor extractPageParams,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl,
            {String? inlineRule})?
        onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})?
        onForwardDetail,
    List<RuleItem>? currentItems,
  }) async {
    final showLoading = !item.url.toString().contains('#noLoading#');
    final loading = ActionLoadingOverlay();
    if (showLoading && context.mounted) loading.show(context);

    final engine =
        HikerIsolateRunner.acquire(rule: rule, timeout: const Duration(seconds: 40));
    bool didTriggerRefresh = false;
    bool didTriggerBack = false;
    HikerUiAction? pendingSelectAction;
    bool qrDialogOpen = false;
    engine.onRefresh = () => didTriggerRefresh = true;
    engine.onVarChanged = onVarChanged;
    engine.onUiAction = (action) {
      if (action.action == 'showSelectOptions') {
        pendingSelectAction = action;
        loading.close();
        return;
      }
      if (action.action == 'showQRCode') {
        loading.close();
        final qrText = action.payload is Map ? (action.payload['text']?.toString() ?? '') : '';
        if (qrText.isNotEmpty && context.mounted && !qrDialogOpen) {
          qrDialogOpen = true;
          unawaited(ActionDialogHelper.showQrCodeDialog(
            context,
            text: qrText,
            onClosed: () => qrDialogOpen = false,
          ));
        }
        return;
      }
      onUiAction?.call(action);
    };
    engine.onBack = (refresh) {
      didTriggerBack = true;
      loading.close();
      if (onBack != null) {
        onBack(refresh);
      } else if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(refresh);
      }
    };

    List<RuleItem> jsResult = [];
    try {
      final initParams = {
        ...extractPageParams(null, currentUrl),
        ...extractPageParams(item, null),
        '__clickedItem': item.toJson(),
      };
      final needsSiblingItems = code.contains('findItem') ||
          code.contains('__HK_ITEMS__') ||
          code.contains('ItemsByCls');
      RuleItem compactItem(RuleItem e) {
        if (identical(e, item) || e.extra.isEmpty) return e;
        final ruleStr = e.extra['RULE'];
        if (ruleStr is String && ruleStr.length > 8192) {
          final trimmedExtra = Map<String, dynamic>.from(e.extra)..remove('RULE');
          return e.copyWith(extra: trimmedExtra);
        }
        return e;
      }
      final mergedItems = <RuleItem>[
        if (needsSiblingItems && currentItems != null)
          ...currentItems.map(compactItem),
        if (!needsSiblingItems ||
            currentItems == null ||
            !currentItems.any((e) => identical(e, item) || (e.url == item.url && e.title == item.title)))
          item,
      ];
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: 1,
        input: inputVal,
        myIndex: myIndex,
        initialHtml: currentHtml,
        initialPageParams: initParams,
        initialItems: mergedItems,
        prefetchUrl: false,
      );

      jsResult = await engine.executeCode('js:$code', fromAction: true);
      if (qrDialogOpen && context.mounted) {
        qrDialogOpen = false;
        Navigator.of(context, rootNavigator: true).maybePop();
      }
      jsResult = await ActionLoadingOverlay.refreshIfExpiredSingleMedia(
        jsResult: jsResult, rule: rule, code: code, currentUrl: currentUrl,
        inputVal: inputVal, myIndex: myIndex, currentHtml: currentHtml,
        pageParams: initParams, currentItems: currentItems,
      );

      if (pendingSelectAction != null && context.mounted) {
        loading.close();
        var usedSelectDialog = false;
        List<RuleItem> latestSelectItems = jsResult;
        for (var chainStep = 0; chainStep < 5 && pendingSelectAction != null; chainStep++) {
          if (!context.mounted) return;
          final payload = pendingSelectAction!.payload;
          pendingSelectAction = null;
          if (payload is! Map) break;
          final selectTitle = payload['title']?.toString() ?? '请选择';
          final optionLabels = ActionDialogHelper.extractOptionLabels(payload['options']);
          final selectedIdx = payload['selectedIndex'] is num ? (payload['selectedIndex'] as num).toInt() : null;
          final extraButtonTitle = payload['extraButtonTitle']?.toString();
          if (optionLabels.isEmpty && (extraButtonTitle == null || extraButtonTitle.trim().isEmpty)) break;
          final selected = await ActionDialogHelper.showSelectBottomSheet(
            context,
            title: selectTitle,
            options: optionLabels,
            initialSelectedIndex: selectedIdx,
            extraButtonTitle: extraButtonTitle,
          );
          if (selected == null || !context.mounted) return;
          usedSelectDialog = true;
          final callbackJs = (payload['js'] ?? payload['callback'])?.toString();
          if (callbackJs == null || callbackJs.trim().isEmpty) return;
          if (context.mounted) loading.show(context, message: '正在切换...');
          final actionScript = ActionDialogHelper.buildSelectCallbackScript(callbackJs, selected);
          latestSelectItems = await engine.executeCode('js:$actionScript', fromAction: true);
          await HikerIsolateRunner.drainStorageWrites();
        }
        if (usedSelectDialog) {
          if (!context.mounted) return;
          await ActionScriptResultDispatcher.dispatch(
            context: context, jsResult: latestSelectItems, rule: rule, item: item,
            currentUrl: currentUrl, currentHtml: currentHtml, loading: loading,
            didTriggerBack: didTriggerBack, didTriggerRefresh: didTriggerRefresh,
            hasUiActions: engine.collectedUiActions.isNotEmpty,
            invalidatePoolOnRefresh: true,
            dispatchClick: dispatchClick, onVarChanged: onVarChanged, onRefresh: onRefresh,
            onPlayVideo: onPlayVideo, onBack: onBack, onUpdateItems: onUpdateItems,
            onReplaceSingleItem: onReplaceSingleItem, onUiAction: onUiAction,
            onForwardSubpage: onForwardSubpage, onForwardDetail: onForwardDetail,
            currentItems: currentItems,
          );
          return;
        }
      }

      if (!context.mounted) return;
      await ActionScriptResultDispatcher.dispatch(
        context: context, jsResult: jsResult, rule: rule, item: item,
        currentUrl: currentUrl, currentHtml: currentHtml, loading: loading,
        didTriggerBack: didTriggerBack, didTriggerRefresh: didTriggerRefresh,
        hasUiActions: engine.collectedUiActions.isNotEmpty,
        // refreshPage 后必须使该规则暖 Isolate 失效，避免复用带旧 __varCache/模块闭包的 Worker
        invalidatePoolOnRefresh: true,
        dispatchClick: dispatchClick, onVarChanged: onVarChanged, onRefresh: onRefresh,
        onPlayVideo: onPlayVideo, onBack: onBack, onUpdateItems: onUpdateItems,
        onReplaceSingleItem: onReplaceSingleItem, onUiAction: onUiAction,
        onForwardSubpage: onForwardSubpage, onForwardDetail: onForwardDetail,
        currentItems: currentItems,
      );
    } catch (e, st) {
      loading.close();
      debugPrint('[ActionScriptHandler] 脚本执行异常: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('脚本执行异常: $e')),
        );
      }
    } finally {
      loading.close();
      engine.recycleOrDispose();
    }
  }
}
