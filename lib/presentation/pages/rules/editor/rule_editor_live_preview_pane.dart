import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/device/device_profile.dart';
import '../../../../core/engine/episode_cluster.dart';
import '../../../../core/engine/hiker_isolate_runner.dart';
import '../../../../core/engine/hiker_ui_action_batcher.dart';
import '../../../../core/engine/hiker_ui_actions.dart';
import '../../../../core/player/player_launch_guard.dart';
import '../../../../core/router/hiker_action.dart';
import '../../../../core/router/hiker_media_router.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../domain/models/col_type.dart';
import '../../../../domain/models/rule.dart';
import '../../../../domain/models/rule_item.dart';
import '../../../../domain/models/rule_item_filter.dart';
import '../../../components/col_type_sliver_builder.dart';
import '../../../components/col_types/interactive_input_tile.dart';
import '../../../components/hiker_embedded_webview.dart';
import '../../player_page.dart';

/// 规则草稿真实交互试跑渲染容器
///
/// 采用与正式小程序完全一致的 [ColTypeSliverBuilder] 与 [HikerEmbeddedWebview] 渲染流水线，
/// 并通过 [HikerActionDispatcher] 透传内存未保存草稿 [draftRule]，支持点击交互、动态 UI 更新、
/// 子页面/二级详情下钻及音视频播放，绝不向 `hk_rules` 落库。
class RuleEditorLivePreviewPane extends StatefulWidget {
  final HikerRule draftRule;
  final HikerRuleDraftRunResult result;
  final List<RuleItem> items;
  final HikerDraftEntry entry;
  final String? pagePath;
  final bool phoneViewport;
  final Future<void> Function() onRefresh;
  final ValueChanged<List<RuleItem>> onItemsChanged;
  final void Function(RuleItem item) onTestItemTarget;

  const RuleEditorLivePreviewPane({
    super.key,
    required this.draftRule,
    required this.result,
    required this.items,
    required this.entry,
    required this.phoneViewport,
    required this.onRefresh,
    required this.onItemsChanged,
    required this.onTestItemTarget,
    this.pagePath,
  });

  @override
  State<RuleEditorLivePreviewPane> createState() =>
      _RuleEditorLivePreviewPaneState();
}

class _RuleEditorLivePreviewPaneState extends State<RuleEditorLivePreviewPane> {
  @override
  void dispose() {
    HikerUiActionBatcher.disposeFor(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.items;
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 220,
              child: Center(
                child: Text(
                  widget.result.success
                      ? '本轮试跑返回条目为空 ([])，下拉或点击「试跑预览」重跑'
                      : '试跑执行未返回条目，请检查左侧脚本或下方错误日志',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: theme.hintColor),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final previewBody = _buildInteractiveContent(context, items);
    if (!widget.phoneViewport) return previewBody;

    return Container(
      color: theme.colorScheme.surfaceContainerLowest,
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390),
        child: Container(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withAlpha(150),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(24),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: previewBody,
        ),
      ),
    );
  }

  Widget _buildInteractiveContent(BuildContext context, List<RuleItem> items) {
    final isSingleWebview =
        items.length == 1 && items.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = items.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        !it.desc!.contains('list&&') &&
        (it.desc!.contains('float') ||
            it.desc!.contains('100%') ||
            it.desc!.contains('full')));
    final webItem = isSingleWebview
        ? items.first
        : items.cast<RuleItem?>().firstWhere(
              (it) => it?.colType == ArticleColType.x5WebviewSingle,
              orElse: () => null,
            );
    final webUrl = (webItem?.url ?? '').trim();
    final hasWebSource = webUrl.isNotEmpty ||
        (webItem?.extra['html'] != null &&
            webItem!.extra['html'].toString().trim().isNotEmpty) ||
        (webItem?.extra['js'] != null &&
            webItem!.extra['js'].toString().trim().isNotEmpty);

    if ((isSingleWebview || isFloatWebview) &&
        webItem != null &&
        hasWebSource) {
      return HikerEmbeddedWebview(
        url: webUrl,
        ruleTitle: widget.draftRule.title.trim().isEmpty
            ? '草稿试跑'
            : widget.draftRule.title,
        extra: webItem.extra,
        onMediaDetected: (streamUrl) => _playDetectedMedia(context, streamUrl),
        onBackWithRefresh: (refresh) {
          if (refresh) widget.onRefresh();
        },
      );
    }

    final displayItems = RuleItemFilter.filterDisplayItems(
      items: items,
      isRootHome: widget.entry == HikerDraftEntry.home,
      hideRuleSearch: false,
      entry: widget.entry.name,
      path: widget.pagePath,
    );

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ColTypeSliverBuilder.buildPortalScrollView(
        horizontalPadding:
            widget.phoneViewport ? 12.0 : (isTv ? 22.0 : (isExpanded ? 18.0 : 12.0)),
        verticalPadding: 8,
        maxWidth: widget.phoneViewport ? 390.0 : (isTv ? 1680.0 : double.infinity),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        items: displayItems,
        onItemTap: (item) => _handlePreviewItemTap(context, item),
        onLongPress: (item) => _showInspectSheet(context, item),
        onPlayMedia: (streamUrl) => _playDetectedMedia(context, streamUrl),
      ),
    );
  }

  void _playDetectedMedia(BuildContext context, String streamUrl) {
    HikerMediaRouter.openDetected(
      context,
      streamUrl,
      title: widget.draftRule.title.trim().isEmpty
          ? '草稿试跑'
          : widget.draftRule.title,
      rule: widget.draftRule,
      detailUrl: widget.result.resolvedUrl,
    );
  }

  Future<void> _handlePreviewItemTap(BuildContext context, RuleItem item) async {
    final activeRule = widget.draftRule;
    final targetUrl = (item.url ?? '').trim();

    if (item.colType == ArticleColType.input &&
        (targetUrl == 'hiker://empty' || targetUrl.isEmpty)) {
      InteractiveInputTile.syncOnChange(
        item.extra['onChange']?.toString(),
        item.input ?? '',
        ruleTitle: activeRule.title,
      );
      final nextAction = widget.items.cast<RuleItem?>().firstWhere(
        (it) {
          if (it == null || it == item) return false;
          final u = (it.url ?? '').trim();
          if (u.isEmpty || u == 'hiker://empty') return false;
          if (it.colType == ArticleColType.pic1Full ||
              it.colType == ArticleColType.pic1Center) {
            return false;
          }
          return u.contains('@lazyRule=') ||
              u.contains('@rule=') ||
              u.contains('toast://') ||
              u.startsWith('http');
        },
        orElse: () => null,
      );
      if (nextAction != null && context.mounted) {
        await _handlePreviewItemTap(context, nextAction);
      }
      return;
    }

    await HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: activeRule,
      onVarChanged: (k, v) =>
          HikerIsolateRunner.enqueueVarWrite(k, v, activeRule.title),
      onRefresh: () async {
        await widget.onRefresh();
      },
      onUpdateItems: (next) {
        if (mounted) widget.onItemsChanged(next);
      },
      onReplaceSingleItem: (oldItem, newItem) {
        if (!mounted) return;
        final next = List<RuleItem>.from(widget.items);
        final idx = next.indexOf(oldItem);
        if (idx >= 0) {
          next[idx] = newItem;
          widget.onItemsChanged(next);
        }
      },
      onUiAction: (action) {
        HikerUiActionBatcher.enqueueFor(this, action, (batch) {
          if (!mounted) return;
          widget.onItemsChanged(HikerUiActions.applyActions(widget.items, batch));
        });
      },
      onPlayVideo: (videoUrl, title) {
        final safeVideoUrl = videoUrl.trim();
        final safeTitle = title.trim().isNotEmpty ? title.trim() : item.title;
        final fusedUrl = EpisodeCluster.resolveFusedVideoUrl(
          widget.items,
          item,
          resolvedUrl: safeVideoUrl,
        );
        final playlist = EpisodeCluster.buildPlayerPlaylist(widget.items, item);
        PlayerLaunchGuard.pushVideoPlayerRoute(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerPage(
              videoUrl: fusedUrl.isNotEmpty ? fusedUrl : safeVideoUrl,
              title: safeTitle.isNotEmpty ? safeTitle : '草稿试跑播放',
              ruleTitle: activeRule.title,
              detailUrl: widget.result.resolvedUrl,
              episodes:
                  playlist.episodes.isNotEmpty ? playlist.episodes : null,
              initialEpisodeIndex: playlist.initialIndex,
            ),
          ),
        );
      },
      currentUrl: widget.result.resolvedUrl.isNotEmpty
          ? widget.result.resolvedUrl
          : activeRule.url,
      currentItems: widget.items,
    );
  }

  Future<void> _showInspectSheet(BuildContext context, RuleItem item) async {
    final pretty = const JsonEncoder.withIndent('  ').convert(item.toJson());
    final hasTarget = (item.url ?? '').trim().isNotEmpty &&
        (item.url ?? '').trim() != 'hiker://empty';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title.isEmpty ? '条目检查 (${item.colType.code})' : item.title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: SelectableText(
                    pretty,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: pretty));
                      Navigator.of(ctx).pop();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制条目 JSON')),
                      );
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('复制 JSON'),
                  ),
                  const SizedBox(width: 8),
                  if (hasTarget)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        widget.onTestItemTarget(item);
                      },
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('带入此链接试跑'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
