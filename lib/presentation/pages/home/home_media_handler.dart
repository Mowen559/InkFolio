import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/router/action/comic_context_helper.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/col_types/interactive_input_tile.dart';
import '../../components/hiker_rich_text.dart';
import 'home_inline_player_host.dart';
import 'home_item_context_menu.dart';

/// 首页条目交互、富媒体播放与长按菜单分发处理器
///
/// 专职负责条目点击分发 (包含免责声明拦截与智能输入框联动)、多媒体直开与长按菜单。
class HomeMediaHandler {
  final BuildContext Function() contextProvider;
  final HikerRule? Function() currentRuleProvider;
  final List<PageFrame> pageStack;
  final String? Function() preloadedHtmlProvider;
  final void Function(VoidCallback fn) setState;
  final VoidCallback onRefreshCurrentFrame;
  final VoidCallback? onPopFrame;
  final void Function(HikerRule rule) onSwitchRule;
  final Future<void> Function(RuleItem item, String path, String targetUrl, {String? inlineRule}) onForwardSubpage;
  final Future<void> Function(RuleItem item, String targetUrl, {String? inlineRule}) onForwardDetail;
  final void Function(String category) onExecuteCurrentRule;

  HomeMediaHandler({
    required this.contextProvider,
    required this.currentRuleProvider,
    required this.pageStack,
    required this.preloadedHtmlProvider,
    required this.setState,
    required this.onRefreshCurrentFrame,
    this.onPopFrame,
    required this.onSwitchRule,
    required this.onForwardSubpage,
    required this.onForwardDetail,
    required this.onExecuteCurrentRule,
  });

  BuildContext get context => contextProvider();
  HikerRule? get currentRule => currentRuleProvider();

  /// 长按条目弹出海阔标准操作菜单 (复制链接/标题/收藏/浏览器打开)
  void showItemContextMenu(RuleItem item) {
    HomeItemContextMenu.show(
      context,
      item: item,
      currentRule: currentRule,
    );
  }

  /// 直播流与多媒体直接嗅探播放
  void handlePlayMedia(String streamUrl, String title, {RuleItem? anchorItem}) {
    HikerMediaRouter.openDetected(
      context,
      streamUrl,
      title: title,
      rule: currentRule,
      detailUrl: pageStack.lastOrNull?.targetUrl,
      items: pageStack.lastOrNull?.items,
      anchorItem: anchorItem,
    );
  }

  /// 处理条目点击总入口
  void handleItemTap(RuleItem item) {
    final rule = currentRule;
    if (rule == null) return;

    final rawUrl = (item.url ?? '').trim();

    // 1. 免责声明与条款确认拦截
    if (_isTermsAgreementItem(item, rawUrl)) {
      _handleTermsAgreement(rule);
      return;
    }

    // 2. 智能提交联动：在二级子页面/动态页面 (如验证码输入页) 中，当用户按回车或点输入框右侧确认/提交按钮时，
    // 若输入框自身 URL 为空或 hiker://empty，先同步 onChange 变量并自动寻找当前页面中下一个具备有效操作的条目
    if (item.colType == ArticleColType.input && (rawUrl == 'hiker://empty' || rawUrl.isEmpty)) {
      InteractiveInputTile.syncOnChange(
        item.extra['onChange']?.toString(),
        item.input ?? '',
        ruleTitle: rule.title,
      );
      final nextActionItem = _findNextSubstantiveActionItem(item);
      if (nextActionItem != null) {
        handleItemTap(nextActionItem);
        return;
      }
    }

    // 3. 正常点击分发（单飞门禁 + 代次防穿透）
    final topFrame = pageStack.lastOrNull;
    final dispatchItem = ComicContextHelper.prepareFrameClickItem(
      item: item,
      topFrame: topFrame,
      resolvedSeriesTitle: topFrame != null ? HomeInlinePlayerHost.resolveSeriesTitle(topFrame) : null,
      isFrameContext: pageStack.length > 1,
    );
    final currentTargetUrl = topFrame?.targetUrl ?? rule.url;
    PlayerLaunchGuard.runGuardedAction(
      () async {
        final tapGen = PlayerLaunchGuard.currentGeneration;
        await HikerActionDispatcher.dispatchClick(
          context: context, item: dispatchItem, rule: rule,
          onVarChanged: (k, v) => HikerIsolateRunner.enqueueVarWrite(k, v, rule.title),
          onRefresh: onRefreshCurrentFrame,
          onBack: (refresh) {
            if (pageStack.length > 1) {
              if (onPopFrame != null) { onPopFrame!(); } else { setState(() => pageStack.removeLast()); }
              if (refresh) onRefreshCurrentFrame();
            } else if (refresh) {
              onRefreshCurrentFrame();
            }
          },
          onUpdateItems: (items) {
            if (pageStack.isNotEmpty) setState(() => pageStack[pageStack.length - 1] = pageStack.last.copyWith(items: items));
          },
          onReplaceSingleItem: (oldItem, newItem) {
            if (pageStack.isNotEmpty) {
              final currentItems = List<RuleItem>.from(pageStack.last.items);
              final idx = currentItems.indexWhere((it) => identical(it, oldItem) || (it.title == oldItem.title && it.url == oldItem.url));
              if (idx != -1) { currentItems[idx] = newItem; setState(() => pageStack[pageStack.length - 1] = pageStack.last.copyWith(items: currentItems)); }
            }
          },
          onUiAction: (action) {
            if (pageStack.isNotEmpty) setState(() => pageStack[pageStack.length - 1] = pageStack.last.copyWith(items: HikerUiActions.applyActions(pageStack.last.items, [action])));
          },
          onForwardSubpage: (it, path, targetUrl, {inlineRule}) => onForwardSubpage(it, path, targetUrl, inlineRule: inlineRule),
          onForwardDetail: (it, targetUrl, {inlineRule}) => onForwardDetail(it, targetUrl, inlineRule: inlineRule),
          onSwitchRule: (ruleTitle, category) async {
            final target = await AppDatabase.instance.getRuleByTitle(ruleTitle);
            if (target != null) {
              onSwitchRule(target);
              if (category != null && category.isNotEmpty) onExecuteCurrentRule(category);
            }
          },
          onPlayVideo: (url, title) { if (PlayerLaunchGuard.isCurrentGeneration(tapGen)) _navigateToPlayer(dispatchItem, url, title, rule); },
          currentUrl: currentTargetUrl, currentHtml: preloadedHtmlProvider(), currentItems: topFrame?.items,
        );
      },
      dedupeKey: 'media:${item.title}:$rawUrl',
    );
  }

  bool _isTermsAgreementItem(RuleItem item, String rawUrl) {
    return rawUrl == 'toast://请认真阅读以上内容' ||
        item.title.contains('秒后继续') ||
        item.title.contains('我同意以上要求');
  }

  void _handleTermsAgreement(HikerRule rule) {
    AppDatabase.instance.putVar('${rule.title}@first', rule.version);
    AppDatabase.instance.clearRuleCache('${rule.id}_');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已确认使用条款，正在进入主页...'),
        duration: Duration(seconds: 1),
      ),
    );
    onRefreshCurrentFrame();
  }

  RuleItem? _findNextSubstantiveActionItem(RuleItem item) {
    final currentFrameItems = pageStack.isNotEmpty ? pageStack.last.items : const <RuleItem>[];
    return currentFrameItems.cast<RuleItem?>().firstWhere(
      (it) {
        if (it == null || it == item) return false;
        final u = (it.url ?? '').trim();
        if (u.isEmpty || u == 'hiker://empty') return false;
        if (it.colType == ArticleColType.pic1Full || it.colType == ArticleColType.pic1Center) return false;
        return u.contains('@lazyRule=') || u.contains('@rule=') || u.contains('toast://') || u.startsWith('http');
      },
      orElse: () => null,
    );
  }

  void _navigateToPlayer(RuleItem item, String url, String title, HikerRule rule) {
    if (HikerMediaRouter.tryDispatchAudio(
      context,
      url: url,
      title: title,
      rule: rule,
      detailUrl: pageStack.lastOrNull?.targetUrl ?? '',
      items: pageStack.lastOrNull?.items,
      anchorItem: item,
    )) {
      return;
    }

    final topFrame = pageStack.isNotEmpty ? pageStack.last : null;
    final isDetailFrame = topFrame?.entry == 'detail';
    final seriesTitle = isDetailFrame ? (topFrame?.pageTitle ?? '') : '';
    final cleanEp = HikerRichText.getPlainText(title).trim();
    final displayTitle = (seriesTitle.isNotEmpty && cleanEp.isNotEmpty && !cleanEp.contains(seriesTitle))
        ? '$seriesTitle - $cleanEp'
        : (cleanEp.isNotEmpty ? cleanEp : (seriesTitle.isNotEmpty ? seriesTitle : '正在播放'));
    final playlist = topFrame != null
        ? EpisodeCluster.buildPlayerPlaylist(topFrame.items, item)
        : (episodes: const <Map<String, String>>[], initialIndex: 0);

    PlayerLaunchGuard.pushNamedVideoPlayer(
      context,
      arguments: {
        'videoUrl': url,
        'title': displayTitle,
        if (seriesTitle.isNotEmpty) 'seriesTitle': seriesTitle,
        'ruleTitle': rule.title,
        'detailUrl': isDetailFrame ? topFrame!.targetUrl : item.url,
        if (playlist.episodes.isNotEmpty) 'episodes': playlist.episodes,
        if (playlist.episodes.isNotEmpty) 'initialEpisodeIndex': playlist.initialIndex,
      },
    );
  }
}
