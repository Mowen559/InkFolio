import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/rule_item_filter.dart';
import '../../components/col_type_resolver.dart';
import '../../components/hiker_embedded_webview.dart';
import '../../components/hiker_rich_text.dart';
import 'detail_episode_grid.dart';
import 'detail_hero_header.dart';

/// 详情页主体内容容器（支持嵌入式 WebView、剧集 Hero+选集矩阵与 60 栅格流体排版）
class DetailBodyView extends StatelessWidget {
  final HikerRule rule;
  final RuleItem rootItem;
  final String cleanTargetUrl;
  final String? pageTitle;
  final List<RuleItem> detailItems;
  final List<Map<String, String>> episodes;
  final List<ClusteredEpisode> clusteredEpisodes;
  final int maxLineCount;
  final bool isSeriesDetailMode;
  final bool isSnapshotFallback;
  final bool isFavorite;
  final bool isNovel;
  final bool isComic;
  final bool isAudio;
  final bool isEpisodesReversed;
  final bool isOpeningMedia;
  final int? openingEpisodeIndex;
  final int? playingEpisodeIndex;
  final bool isInlinePlayerActive;
  final String? autoPlayEpisodeTitle;
  final int? initialProgress;
  final int? resumeEpisodeIndex;
  final String? resumeEpisodeTitle;
  final int? resumeProgressSeconds;
  final int Function(List<Map<String, String>> eps, String targetTitle) findMatchingEpisodeIndex;
  final Future<void> Function() onRefresh;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlayFirstEpisode;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenCaptcha;
  final VoidCallback onToggleReversed;
  final VoidCallback onOpenBatchDownload;
  final VoidCallback onToggleMultiLineAggregation;
  final void Function({
    required String url,
    required String title,
    required int index,
    Duration? initialPosition,
  }) onSelectEpisode;
  final void Function(RuleItem item) onItemTap;
  final void Function(String streamUrl, String title) onPlayDetectedMedia;
  final void Function(RuleItem item) onItemLongPress;

  const DetailBodyView({
    super.key,
    required this.rule,
    required this.rootItem,
    required this.cleanTargetUrl,
    required this.pageTitle,
    required this.detailItems,
    required this.episodes,
    required this.clusteredEpisodes,
    required this.maxLineCount,
    required this.isSeriesDetailMode,
    this.isSnapshotFallback = false,
    required this.isFavorite,
    required this.isNovel,
    required this.isComic,
    required this.isAudio,
    required this.isEpisodesReversed,
    required this.isOpeningMedia,
    required this.openingEpisodeIndex,
    this.playingEpisodeIndex,
    this.isInlinePlayerActive = false,
    required this.autoPlayEpisodeTitle,
    required this.initialProgress,
    this.resumeEpisodeIndex,
    this.resumeEpisodeTitle,
    this.resumeProgressSeconds,
    required this.findMatchingEpisodeIndex,
    required this.onRefresh,
    required this.onToggleFavorite,
    required this.onPlayFirstEpisode,
    this.onOpenDownloads,
    this.onOpenCaptcha,
    required this.onToggleReversed,
    required this.onOpenBatchDownload,
    required this.onToggleMultiLineAggregation,
    required this.onSelectEpisode,
    required this.onItemTap,
    required this.onPlayDetectedMedia,
    required this.onItemLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final webview = _buildEmbeddedWebviewIfMatched(context);
    if (webview != null) return webview;

    final effectiveActiveIdx = playingEpisodeIndex ?? resumeEpisodeIndex;
    final activePlaybackUrl = (effectiveActiveIdx != null &&
            effectiveActiveIdx >= 0 &&
            effectiveActiveIdx < episodes.length)
        ? (episodes[effectiveActiveIdx]['primaryUrl'] ?? episodes[effectiveActiveIdx]['url'])
        : null;
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(rule.title);

    if (isSeriesDetailMode && (aggEnabled || isSnapshotFallback)) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isTv ? 1400 : (isExpanded ? 1100 : double.infinity),
          ),
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
            children: [
              DetailHeroHeader(
                item: rootItem,
                rule: rule,
                isFavorite: isFavorite,
                isNovel: isNovel,
                isComic: isComic,
                isAudio: isAudio,
                isOpeningMedia: isOpeningMedia,
                openingEpisodeIndex: openingEpisodeIndex,
                episodes: episodes,
                isInlinePlayerActive: isInlinePlayerActive,
                resumeEpisodeIndex: resumeEpisodeIndex,
                resumeEpisodeTitle: resumeEpisodeTitle,
                resumeProgressSeconds: resumeProgressSeconds,
                onToggleFavorite: onToggleFavorite,
                onPlayFirstEpisode: onPlayFirstEpisode,
                onOpenDownloads: onOpenDownloads,
                onOpenCaptcha: onOpenCaptcha,
                onRefresh: onRefresh,
              ),
              const SizedBox(height: 16),
              DetailEpisodeGrid(
                episodes: episodes,
                isEpisodesReversed: isEpisodesReversed,
                maxLineCount: maxLineCount,
                ruleTitle: rule.title,
                isNovel: isNovel,
                isComic: isComic,
                isAudio: isAudio,
                isOpeningMedia: isOpeningMedia,
                openingEpisodeIndex: openingEpisodeIndex,
                playingEpisodeIndex: playingEpisodeIndex,
                resumeEpisodeIndex: resumeEpisodeIndex,
                resumeProgressSeconds: resumeProgressSeconds,
                onToggleReversed: onToggleReversed,
                onOpenBatchDownload: onOpenBatchDownload,
                onToggleMultiLineAggregation: onToggleMultiLineAggregation,
                onSelectEpisode: (ep, realIndex) {
                  final autoEp = autoPlayEpisodeTitle ?? resumeEpisodeTitle;
                  final matchIdx = autoEp != null && autoEp.trim().isNotEmpty
                      ? findMatchingEpisodeIndex(episodes, autoEp)
                      : (resumeEpisodeIndex ?? -1);
                  final isTargetEp = matchIdx == realIndex;
                  final progressSec = initialProgress ?? resumeProgressSeconds;
                  final initialPos = isTargetEp && progressSec != null && progressSec > 3
                      ? Duration(seconds: progressSec)
                      : null;
                  final epUrl = ep['url'] ?? '';
                  if (epUrl.isEmpty) return;
                  final cleanTitle = HikerRichText.getPlainText(ep['title'] ?? '${realIndex + 1}');
                  onSelectEpisode(
                    url: epUrl,
                    title: '${HikerRichText.getPlainText(rootItem.title)} - $cleanTitle',
                    index: realIndex,
                    initialPosition: initialPos,
                  );
                },
              ),
              if (!isSnapshotFallback) _buildRemainingGrid(context, activePlaybackUrl),
            ],
          ),
        ),
      );
    }

    final displayItems = RuleItemFilter.filterDisplayItems(
      items: detailItems,
      isRootHome: false,
      hideRuleSearch: AppSettings.instance.isHideRuleSearchInputForRule(rule.title),
      entry: 'detail',
    );
    final showAggRestorePill = isSeriesDetailMode && !aggEnabled && maxLineCount >= 2;
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          isExpanded ? 24 : 14,
          10,
          isExpanded ? 24 : 14,
          10 + bottomInset,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isTv ? 1680 : double.infinity),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showAggRestorePill) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: ActionChip(
                      avatar: Icon(Icons.layers_outlined, size: 15, color: theme.colorScheme.primary),
                      label: Text('单线原始 · 切回聚合 ($maxLineCount线)', style: const TextStyle(fontSize: 12)),
                      onPressed: onToggleMultiLineAggregation,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                LayoutBuilder(
                  builder: (lbCtx, constraints) {
                    return StaggeredGrid.count(
                      crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      children: ColTypeResolver.buildFlowTiles(
                        context: context,
                        items: displayItems,
                        availableWidth: constraints.maxWidth,
                        activePlaybackUrl: activePlaybackUrl,
                        onItemTap: onItemTap,
                        onPlayMedia: (streamUrl) => onPlayDetectedMedia(streamUrl, rootItem.title),
                        onLongPress: onItemLongPress,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 判断详情页当前条目是否触发全屏嵌入式 WebView 独占模式
  static bool isStandaloneWebview({
    required RuleItem rootItem,
    required List<RuleItem> detailItems,
    required String cleanTargetUrl,
  }) {
    final isSingleWebview =
        detailItems.length == 1 && detailItems.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = detailItems.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        !it.desc!.contains('list&&') &&
        it.desc!.contains('float'));
    final isItemWebview = rootItem.colType == ArticleColType.x5WebviewSingle;
    if (!isSingleWebview && !isFloatWebview && !isItemWebview) return false;
    final webItem = isSingleWebview
        ? detailItems.first
        : detailItems.firstWhere(
            (it) => it.colType == ArticleColType.x5WebviewSingle,
            orElse: () => rootItem,
          );
    final targetWebUrl = (webItem.url ?? cleanTargetUrl).trim();
    return targetWebUrl.isNotEmpty ||
        (webItem.extra['html'] != null && webItem.extra['html'].toString().trim().isNotEmpty) ||
        (webItem.extra['js'] != null && webItem.extra['js'].toString().trim().isNotEmpty);
  }

  Widget? _buildEmbeddedWebviewIfMatched(BuildContext context) {
    final isSingleWebview =
        detailItems.length == 1 && detailItems.first.colType == ArticleColType.x5WebviewSingle;
    if (!isStandaloneWebview(
      rootItem: rootItem,
      detailItems: detailItems,
      cleanTargetUrl: cleanTargetUrl,
    )) {
      return null;
    }

    final webItem = isSingleWebview
        ? detailItems.first
        : detailItems.firstWhere(
            (it) => it.colType == ArticleColType.x5WebviewSingle,
            orElse: () => rootItem,
          );
    final targetWebUrl = (webItem.url ?? cleanTargetUrl).trim();

    return HikerEmbeddedWebview(
      url: targetWebUrl,
      ruleTitle: pageTitle ?? rootItem.title,
      extra: webItem.extra,
      onMediaDetected: (streamUrl) => onPlayDetectedMedia(streamUrl, pageTitle ?? rootItem.title),
      onBack: () => Navigator.of(context).maybePop(),
    );
  }

  Widget _buildRemainingGrid(BuildContext context, String? activePlaybackUrl) {
    final remainingItems = EpisodeCluster.filterDetailRemainingItems(detailItems, clusteredEpisodes);
    if (remainingItems.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (lbCtx, constraints) {
        return StaggeredGrid.count(
          crossAxisCount: ColTypeResolver.gridCrossAxisCount,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: ColTypeResolver.buildFlowTiles(
            context: context,
            items: remainingItems,
            availableWidth: constraints.maxWidth,
            activePlaybackUrl: activePlaybackUrl,
            onItemTap: onItemTap,
            onPlayMedia: (streamUrl) => onPlayDetectedMedia(streamUrl, rootItem.title),
            onLongPress: onItemLongPress,
          ),
        );
      },
    );
  }

  /// 构建正在解析播放直链的底部悬浮提示胶囊
  static Widget buildOpeningMediaPill(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Positioned(
      bottom: 24,
      left: 20,
      right: 20,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          builder: (context, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(offset: Offset(0, 10 * (1 - value)), child: child),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.88),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: primary.withOpacity(0.55), width: 1.2),
              boxShadow: [BoxShadow(color: primary.withOpacity(0.28), blurRadius: 16, spreadRadius: 2)],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: primary),
                ),
                const SizedBox(width: 10),
                const Text(
                  '正在加载，即将播放...',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 触发详情页网页过盾人机验证弹窗
  static void openCaptchaModal(
    BuildContext context, {
    required String cleanTargetUrl,
    required HikerRule rule,
    required Future<void> Function(String targetUrl) launchCaptcha,
  }) {
    String target = cleanTargetUrl.startsWith('http')
        ? cleanTargetUrl
        : (rule.url.startsWith('http') ? rule.url : '');
    if (target.contains('##')) {
      for (final p in target.split('##')) {
        if (p.startsWith('http://') || p.startsWith('https://')) {
          target = p;
          break;
        }
      }
    }
    if (!target.startsWith('http')) {
      final m = RegExp(r'https?://[a-zA-Z0-9.\-_]+').firstMatch(rule.findRule ?? '');
      if (m != null) target = m.group(0)!;
    }
    if (target.startsWith('http')) {
      launchCaptcha(target);
    }
  }
}
