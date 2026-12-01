import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/hiker_ui_actions.dart';
import '../../presentation/components/hiker_rich_text.dart';
import '../../presentation/pages/subpage_page.dart';
import 'action/action_loading_overlay.dart';
import 'action_dialog_helper.dart';
import 'action_media_parser.dart';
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

  static Future<void> _flushPendingRefresh(BuildContext context, HikerRule rule, bool triggered, FutureOr<void> Function() onRefresh) async {
    if (!triggered) return;
    await HikerIsolateRunner.drainStorageWrites();
    await AppDatabase.instance.clearRuleCache('${rule.id}_');
    if (context.mounted) await Future.sync(onRefresh);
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
    engine.onRefresh = () => didTriggerRefresh = true;
    engine.onVarChanged = onVarChanged;
    engine.onUiAction = (action) {
      if (action.action == 'showSelectOptions') {
        pendingSelectAction = action;
        loading.close();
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
      final initParams = {...extractPageParams(null, currentUrl), ...extractPageParams(item, null)};
      await engine.initSandbox(
        currentUrl: currentUrl, page: 1, input: inputVal, myIndex: myIndex,
        initialHtml: currentHtml, initialPageParams: initParams, initialItems: currentItems,
      );

      jsResult = await engine.executeCode('js:$code', fromAction: true);
      jsResult = await ActionLoadingOverlay.refreshIfExpiredSingleMedia(
        jsResult: jsResult, rule: rule, code: code, currentUrl: currentUrl,
        inputVal: inputVal, myIndex: myIndex, currentHtml: currentHtml,
        pageParams: initParams, currentItems: currentItems,
      );

      if (pendingSelectAction != null && context.mounted) {
        loading.close();
        final payload = pendingSelectAction!.payload;
        if (payload is Map) {
          final selectTitle = payload['title']?.toString() ?? '请选择';
          final optionLabels = ActionDialogHelper.extractOptionLabels(payload['options']);
          final selectedIdx = payload['selectedIndex'] is num ? (payload['selectedIndex'] as num).toInt() : null;
          if (optionLabels.isNotEmpty) {
            final selected = await ActionDialogHelper.showSelectBottomSheet(
              context, title: selectTitle, options: optionLabels, initialSelectedIndex: selectedIdx,
            );
            if (selected != null && context.mounted) {
              final callbackJs = (payload['js'] ?? payload['callback'])?.toString();
              if (callbackJs != null && callbackJs.trim().isNotEmpty) {
                final actionScript = ActionDialogHelper.buildSelectCallbackScript(callbackJs, selected);
                final cbItems = await engine.executeCode('js:$actionScript', fromAction: true);
                await HikerIsolateRunner.drainStorageWrites();
                final first = cbItems.length == 1 ? cbItems.first : null;
                final msg = first == null ? '' : (first.title.startsWith('toast://')
                    ? first.title.replaceFirst('toast://', '')
                    : ((first.url ?? '').startsWith('toast://') ? first.url!.replaceFirst('toast://', '') : ''));
                if (msg.isNotEmpty && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                }
                if (msg.isEmpty || didTriggerRefresh) {
                  HikerIsolateRunner.invalidateRulePool(rule.title);
                  await AppDatabase.instance.clearRuleCache('${rule.id}_');
                  if (context.mounted) onRefresh();
                }
                return;
              }
            }
            return;
          }
        }
      }

      if (jsResult.isNotEmpty) {
        if (jsResult.length == 1) {
          final firstItem = jsResult.first;
          final targetUrl = (firstItem.url ?? '').trim();
          final targetTitle = firstItem.title.trim();

          // 1.1 Toast 提示
          if (targetTitle.startsWith('toast://') || targetUrl.startsWith('toast://') || targetTitle.startsWith('⚠️')) {
            loading.close();
            final rawToast = targetTitle.startsWith('toast://')
                ? targetTitle.replaceFirst('toast://', '')
                : (targetUrl.startsWith('toast://') ? targetUrl.replaceFirst('toast://', '') : targetTitle);
            final toastMsg = ActionDialogHelper.safeDecodeUriComponent(rawToast);
            if (context.mounted) {
              final rootCtx = Navigator.maybeOf(context)?.context ?? context;
              if (rootCtx.mounted) ScaffoldMessenger.of(rootCtx).showSnackBar(SnackBar(content: Text(toastMsg)));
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
                onBack: onBack,
                onUpdateItems: onUpdateItems,
                onReplaceSingleItem: onReplaceSingleItem,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
                currentUrl: currentUrl,
                currentHtml: currentHtml,
              );
            }
            if (context.mounted) await _flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh);
            return;
          }

          // 1.2 复制指令 copy://
          if (targetUrl.startsWith('copy://')) {
            final textToCopy = ActionDialogHelper.safeDecodeUriComponent(targetUrl.replaceFirst(RegExp(r'^copy:\/\/'), ''));
            await Clipboard.setData(ClipboardData(text: textToCopy));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)));
              await _flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh);
            }
            return;
          }

          // 规则结果和原始点击使用相同的导航分流（保持加载遮罩贯穿嗅探与起播切换，无缝衔接到播放器）
          if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty') {
            final media = ActionMediaParser.parseMediaNavigation(targetUrl);
            final srcExtra = (item.url != null && item.url!.isNotEmpty)
                ? {...firstItem.extra, '__sourceActionUrl': item.url}
                : firstItem.extra;
            final resultItem = media != null &&
                    (targetTitle.isEmpty ||
                        targetTitle == targetUrl ||
                        targetTitle.startsWith(RegExp(r'^(?:[\[{]|\w+://)')))
                ? firstItem.copyWith(
                    title: item.title.isNotEmpty ? item.title : (targetTitle.isNotEmpty ? targetTitle : '播放'),
                    img: firstItem.img ?? item.img,
                    extra: srcExtra,
                  )
                : firstItem.copyWith(extra: srcExtra);
            if (context.mounted) {
              await dispatchClick(
                context: context,
                item: resultItem,
                rule: rule,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onPlayVideo: (u, t) {
                  loading.close();
                  onPlayVideo(u, t);
                },
                onBack: onBack,
                onUpdateItems: onUpdateItems,
                onReplaceSingleItem: onReplaceSingleItem,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage == null
                    ? null
                    : (it, path, url, {inlineRule}) {
                        loading.close();
                        return onForwardSubpage(it, path, url, inlineRule: inlineRule);
                      },
                onForwardDetail: onForwardDetail == null
                    ? null
                    : (it, url, {inlineRule}) {
                        loading.close();
                        return onForwardDetail(it, url, inlineRule: inlineRule);
                      },
                currentUrl: currentUrl,
                currentHtml: currentHtml,
              );
            }
            return;
          }
        }

        // 场景 1.5：富文本/简介卡片点击展开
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

        // 场景 2：返回了多项数据或普通条目列表
        if (onUpdateItems != null) {
          onUpdateItems(jsResult);
          return;
        } else if (context.mounted) {
          loading.close();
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

      if (didTriggerBack) return;
      if (didTriggerRefresh) {
        if (context.mounted) await _flushPendingRefresh(context, rule, true, onRefresh);
        return;
      }
      if (engine.collectedUiActions.isNotEmpty) {
        return;
      }

      await Future.delayed(const Duration(milliseconds: 80));
      await HikerIsolateRunner.drainStorageWrites();
      if (context.mounted) await Future.sync(onRefresh);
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
