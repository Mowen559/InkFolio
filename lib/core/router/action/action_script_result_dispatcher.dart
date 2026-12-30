import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/components/hiker_rich_text.dart';
import '../../../presentation/pages/subpage_page.dart';
import '../../database/app_database.dart';
import '../../engine/episode_cluster.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../engine/hiker_ui_actions.dart';
import '../../navigation/safe_navigator.dart';
import '../action_dialog_helper.dart';
import '../action_script_handler.dart';
import 'action_loading_overlay.dart';
import 'comic_context_helper.dart';
import 'page_title_resolver.dart';

/// 脚本求值与 select 弹窗回调结果路由分发器
class ActionScriptResultDispatcher {
  ActionScriptResultDispatcher._();

  static Future<void> flushPendingRefresh(
    BuildContext context,
    HikerRule rule,
    bool triggered,
    FutureOr<void> Function() onRefresh, {
    bool invalidatePool = false,
  }) async {
    if (!triggered) return;
    if (invalidatePool) HikerIsolateRunner.invalidateRulePool(rule.title);
    await HikerIsolateRunner.drainStorageWrites();
    await AppDatabase.instance.clearRuleCache('${rule.id}_');
    if (context.mounted) await Future.sync(onRefresh);
  }

  static Future<void> dispatch({
    required BuildContext context,
    required List<RuleItem> jsResult,
    required HikerRule rule,
    required RuleItem item,
    required String currentUrl,
    String? currentHtml,
    required ActionLoadingOverlay loading,
    required bool didTriggerBack,
    required bool didTriggerRefresh,
    required bool hasUiActions,
    required bool invalidatePoolOnRefresh,
    required ActionClickDispatcher dispatchClick,
    required Function(String key, String value) onVarChanged,
    required FutureOr<void> Function() onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    void Function(bool refresh)? onBack,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(RuleItem oldItem, RuleItem newItem)? onReplaceSingleItem,
    Function(HikerUiAction action)? onUiAction,
    Future<void> Function(RuleItem item, String path, String targetUrl, {String? inlineRule})? onForwardSubpage,
    Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule})? onForwardDetail,
    List<RuleItem>? currentItems,
  }) async {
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
          if (context.mounted && toastMsg.trim().isNotEmpty) {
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
              currentItems: currentItems,
            );
          }
          if (context.mounted) {
            await flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh,
                invalidatePool: invalidatePoolOnRefresh);
          }
          return;
        }

        // 1.2 复制指令 copy://
        if (targetUrl.startsWith('copy://')) {
          final textToCopy = ActionDialogHelper.safeDecodeUriComponent(targetUrl.replaceFirst(RegExp(r'^copy:\/\/'), ''));
          await Clipboard.setData(ClipboardData(text: textToCopy));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)));
            await flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh,
                invalidatePool: invalidatePoolOnRefresh);
          }
          return;
        }

        // 1.3 空协议 hiker://empty（原地不动 / No-Op），避免穿透到 onUpdateItems 或 onRefresh 误刷首页
        if (targetUrl == 'hiker://empty' && (targetTitle.isEmpty || targetTitle == 'hiker://empty')) {
          loading.close();
          if (context.mounted) {
            await flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh,
                invalidatePool: invalidatePoolOnRefresh);
          }
          return;
        }

        // 规则结果和原始点击使用相同的导航分流（保持加载遮罩贯穿嗅探与起播切换，无缝衔接到播放器）
        if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty') {
          final isMediaOrReader =
              ComicContextHelper.isMediaOrReaderProtocolUrl(targetUrl);
          final srcExtra = {
            ...ComicContextHelper.carryComicExtra(item),
            ...firstItem.extra,
            if (item.url != null && item.url!.isNotEmpty)
              '__sourceActionUrl': item.url,
          };
          if (targetUrl.toLowerCase().startsWith('pics://') &&
              (srcExtra['__comicSeriesTitle'] != null ||
                  srcExtra['__seriesTitle'] != null ||
                  EpisodeCluster.isPlayableEpisode(item))) {
            ComicContextHelper.attachChaptersIfMissing(srcExtra, currentItems, item);
          }
          final fallbackSafeTitle = PageTitleResolver.sanitize(item.title) ??
              PageTitleResolver.sanitize(targetTitle) ??
              (targetUrl.toLowerCase().startsWith('pics://') ? '图集阅览' : '播放');
          final resultItem = isMediaOrReader &&
                  (targetTitle.isEmpty ||
                      targetTitle == targetUrl ||
                      targetTitle.startsWith(RegExp(r'^(?:[\[{]|\w+://)')))
              ? firstItem.copyWith(
                  title: fallbackSafeTitle,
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
              currentItems: currentItems,
            );
          }
          return;
        }
      }

      // 场景 1.5：富文本/简介卡片点击展开
      if (jsResult.length == 1 &&
          (item.colType == ArticleColType.richText || item.colType == ArticleColType.longText) &&
          (jsResult.first.colType == ArticleColType.richText ||
              jsResult.first.colType == ArticleColType.longText ||
              jsResult.first.colType == ArticleColType.text1 ||
              jsResult.first.colType == ArticleColType.textCenter1)) {
        final expanded = jsResult.first;
        final cleanExpandedTitle = HikerRichText.getPlainText(expanded.title).trim();
        if (cleanExpandedTitle.isEmpty || cleanExpandedTitle == 'immersiveTheme') return;
        if (onReplaceSingleItem != null) {
          onReplaceSingleItem(item, expanded.copyWith(colType: item.colType));
          return;
        }
      }

      // 场景 2：返回了多项数据或普通条目列表（若已通过 uiActions 原地局部更新，绝不覆盖整页或误推新 SubpagePage）
      if (hasUiActions) {
        loading.close();
        if (context.mounted) {
          await flushPendingRefresh(context, rule, didTriggerRefresh, onRefresh,
              invalidatePool: invalidatePoolOnRefresh);
        }
        return;
      }
      if (onUpdateItems != null) {
        onUpdateItems(jsResult);
        return;
      } else if (context.mounted) {
        loading.close();
        final targetTitle = item.title.isNotEmpty ? item.title : '页面内容';
        final targetUrl = item.url ?? currentUrl;
        final subFuture = SafeNavigator.pushUnique<bool>(
          context,
          MaterialPageRoute<bool>(
            settings: const RouteSettings(name: '/subpage'),
            builder: (_) => SubpagePage(
              rule: rule, subpagePath: targetTitle, initialTitle: targetTitle, targetUrl: targetUrl,
              inlineRule: 'setResult(${jsonEncode(jsResult.map((e) => e.toJson()).toList())});',
              parentItem: item, parentHtml: currentHtml,
            ),
          ),
          dedupeKey: 'subpage:${rule.id}:$targetTitle:$targetUrl',
        );
        subFuture.then((didRefresh) {
          if (didRefresh == true) onRefresh();
        });
        return;
      }
    }

    if (didTriggerBack) return;
    if (didTriggerRefresh) {
      if (context.mounted) {
        await flushPendingRefresh(context, rule, true, onRefresh,
            invalidatePool: invalidatePoolOnRefresh);
      }
      return;
    }
    if (hasUiActions) return;

    if (invalidatePoolOnRefresh) HikerIsolateRunner.invalidateRulePool(rule.title);
    await Future.delayed(const Duration(milliseconds: 80));
    await HikerIsolateRunner.drainStorageWrites();
    await AppDatabase.instance.clearRuleCache('${rule.id}_');
    if (context.mounted) await Future.sync(onRefresh);
  }
}
