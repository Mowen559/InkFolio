import 'package:flutter/material.dart';
import '../../../core/history/history_episode_matcher.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_image.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/media_detail_primitives.dart';
import '../../components/tv_focusable_card.dart';
import '../../kernel/kernel_slot_bar.dart';
import '../../theme/deep_ui_primitives.dart';
import '../../theme/deep_ui_tokens.dart';

/// 详情页顶部 Hero 封面与交互横幅组件 (DetailHeroHeader)
///
/// 专职负责：
/// 1. 封面海报图、标题富文本渲染；
/// 2. 所属规则来源标签展示；
/// 3. 简介多行折叠展示；
/// 4. 一键播放第一集/第一话主行动按钮（带解析 Loading 动效）；
/// 5. 影视/书籍收藏切换按钮（带 TV 遥控器焦点支持）。
class DetailHeroHeader extends StatelessWidget {
  final RuleItem item;
  final HikerRule rule;
  final bool isFavorite;
  final bool isNovel;
  final bool isComic;
  final bool isAudio;
  final bool isOpeningMedia;
  final int? openingEpisodeIndex;
  final List<Map<String, String>> episodes;
  final bool isInlinePlayerActive;
  final int? resumeEpisodeIndex;
  final String? resumeEpisodeTitle;
  final int? resumeProgressSeconds;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlayFirstEpisode;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenCaptcha;
  final Future<void> Function()? onRefresh;

  const DetailHeroHeader({
    super.key,
    required this.item,
    required this.rule,
    required this.isFavorite,
    required this.isNovel,
    required this.isComic,
    required this.isAudio,
    required this.isOpeningMedia,
    required this.openingEpisodeIndex,
    required this.episodes,
    this.isInlinePlayerActive = false,
    this.resumeEpisodeIndex,
    this.resumeEpisodeTitle,
    this.resumeProgressSeconds,
    required this.onToggleFavorite,
    required this.onPlayFirstEpisode,
    this.onOpenDownloads,
    this.onOpenCaptcha,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    if (isInlinePlayerActive) {
      return _buildCompactInlineHeader(context, theme, tokens);
    }

    final hasCover = item.img != null && item.img!.trim().isNotEmpty;
    final cardRadius = BorderRadius.circular(tokens.radiusLg);

    return ClipRRect(
      borderRadius: cardRadius,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: cardRadius,
          border: Border.all(color: tokens.borderSubtle, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: tokens.shadowColor,
              blurRadius: tokens.shadowCardBlur,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            if (hasCover)
              Positioned.fill(
                child: Opacity(
                  opacity: isDark ? 0.30 : 0.20,
                  child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                ),
              ),
            if (hasCover)
              Positioned.fill(
                child: DetailBackdropScrim(bottomTargetColor: tokens.surface),
              ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 精致立体封面图
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(
                            color: isDark ? Colors.white.withOpacity(0.18) : Colors.white.withOpacity(0.9),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(isDark ? 0.42 : 0.16),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SizedBox(
                          width: 112,
                          height: 154,
                          child: HikerImage(
                            imageUrl: item.img,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      // 标题、来源与简介
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            HikerRichText(
                              text: item.title,
                              style: DeepTypography.display(tokens, size: 19),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 8),
                            SharedStatusPill(label: rule.title),
                            const SizedBox(height: 10),
                            if (item.desc != null && item.desc!.isNotEmpty)
                              HikerRichText(
                                text: item.desc!,
                                style: DeepTypography.body(tokens, size: 12.5),
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  // 播放主行动按钮行
                  Row(
                    children: [
              Expanded(
                child: Builder(
                  builder: (_) {
                    final hasResume = resumeEpisodeIndex != null &&
                        resumeEpisodeIndex! >= 0 &&
                        resumeEpisodeIndex! < episodes.length &&
                        episodes.isNotEmpty;
                    final targetIndex = hasResume ? resumeEpisodeIndex! : 0;
                    final rawResumeTitle = (resumeEpisodeTitle != null && resumeEpisodeTitle!.trim().isNotEmpty)
                        ? resumeEpisodeTitle!
                        : (hasResume ? (episodes[targetIndex]['title'] ?? '') : '');
                    final cleanResumeTitle = HikerRichText.getPlainText(rawResumeTitle).trim();
                    final isOpeningTarget = isOpeningMedia && openingEpisodeIndex == targetIndex;
                    final String actionLabel;
                    if (isOpeningTarget) {
                      actionLabel = hasResume ? '正在解析续播...' : '正在解析起播...';
                    } else if (hasResume) {
                      final verb = isNovel ? '继续阅读' : (isComic ? '继续阅览' : (isAudio ? '继续收听' : '继续播放'));
                      final timeSuffix = (resumeProgressSeconds != null && resumeProgressSeconds! > 3)
                          ? ' · ${HistoryEpisodeMatcher.formatDurationShort(resumeProgressSeconds!)}'
                          : '';
                      actionLabel = cleanResumeTitle.isNotEmpty
                          ? '$verb $cleanResumeTitle$timeSuffix'
                          : '$verb$timeSuffix';
                    } else if (isNovel) {
                      actionLabel = episodes.isNotEmpty ? '立即阅读 第一章' : '立即开始阅读';
                    } else if (isComic) {
                      actionLabel = episodes.isNotEmpty ? '立即阅览 第一话' : '立即开始阅览';
                    } else if (isAudio) {
                      actionLabel = episodes.isNotEmpty ? '立即收听 第一集' : '立即开始收听';
                    } else {
                      actionLabel = episodes.isNotEmpty ? '立即播放 第一集' : '立即开始播放';
                    }
                    return TvFocusable(
                      onTap: isOpeningMedia ? null : onPlayFirstEpisode,
                      canRequestFocus: !isOpeningMedia,
                      child: ExcludeFocus(
                        child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        icon: isOpeningTarget
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: DeepTypography.onColor(tokens.accent),
                                ),
                              )
                            : Icon(
                                isNovel
                                    ? Icons.menu_book
                                    : (isComic
                                        ? Icons.auto_stories
                                        : (isAudio
                                            ? Icons.headphones
                                            : Icons.play_arrow)),
                              ),
                        label: Text(
                          actionLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                        ),
                        onPressed: isOpeningMedia ? null : onPlayFirstEpisode,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              TvFocusable(
                onTap: onToggleFavorite,
                child: ExcludeFocus(
                  child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        vertical: 12, horizontal: 16),
                  ),
                  icon: Icon(
                    isFavorite ? Icons.favorite : Icons.favorite_border,
                    color: isFavorite ? Colors.red : null,
                  ),
                  label: Text(isFavorite ? '已收藏' : '收藏'),
                  onPressed: onToggleFavorite,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: KernelSlotBar(
                slotName: 'detail.actions',
                evalContext: {
                  'surface': 'detail',
                  'title': item.title,
                  'detailUrl': item.url,
                  'coverUrl': item.img,
                  'ruleTitle': rule.title,
                  'ruleId': rule.id,
                  'mediaType': isNovel ? 'novel' : (isComic ? 'comic' : (isAudio ? 'audio' : 'video')),
                  'episodeCount': episodes.length,
                },
              ),
            ),
          ),
        ],
      ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactInlineHeader(BuildContext context, ThemeData theme, DeepUiTokens tokens) {
    bool showDesc = false;
    final hasDesc = item.desc != null && item.desc!.trim().isNotEmpty;
    return StatefulBuilder(
      builder: (ctx, setLocalState) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          border: Border.all(color: tokens.borderSubtle, width: 0.85),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: HikerRichText(
                    text: item.title,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (hasDesc)
                  TvFocusable(
                    borderRadius: BorderRadius.circular(8),
                    scaleMultiplier: 1.04,
                    onTap: () => setLocalState(() => showDesc = !showDesc),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('简介', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                          Icon(
                            showDesc ? Icons.keyboard_arrow_up_rounded : Icons.chevron_right_rounded,
                            size: 16,
                            color: theme.hintColor,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(rule.title, style: TextStyle(fontSize: 11, color: theme.colorScheme.primary)),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onOpenDownloads != null)
                        TvFocusable(
                          borderRadius: BorderRadius.circular(18),
                          onTap: onOpenDownloads,
                          child: ExcludeFocus(
                            child: IconButton(
                              icon: const Icon(Icons.download_for_offline_outlined, size: 20),
                              tooltip: '离线管理',
                              visualDensity: VisualDensity.compact,
                              onPressed: onOpenDownloads,
                            ),
                          ),
                        ),
                      if (onOpenCaptcha != null)
                        TvFocusable(
                          borderRadius: BorderRadius.circular(18),
                          onTap: onOpenCaptcha,
                          child: ExcludeFocus(
                            child: IconButton(
                              icon: const Icon(Icons.security_outlined, size: 20),
                              tooltip: '网页过盾验证',
                              visualDensity: VisualDensity.compact,
                              onPressed: onOpenCaptcha,
                            ),
                          ),
                        ),
                      if (onRefresh != null)
                        TvFocusable(
                          borderRadius: BorderRadius.circular(18),
                          onTap: onRefresh,
                          child: ExcludeFocus(
                            child: IconButton(
                              icon: const Icon(Icons.refresh_rounded, size: 20),
                              tooltip: '刷新',
                              visualDensity: VisualDensity.compact,
                              onPressed: onRefresh,
                            ),
                          ),
                        ),
                      const SizedBox(width: 4),
                      TvFocusable(
                        borderRadius: BorderRadius.circular(18),
                        onTap: onToggleFavorite,
                        child: ExcludeFocus(
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            ),
                            icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, size: 17, color: isFavorite ? Colors.red : null),
                            label: Text(isFavorite ? '已收藏' : '收藏', style: const TextStyle(fontSize: 12.5)),
                            onPressed: onToggleFavorite,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (hasDesc && showDesc) ...[
              const SizedBox(height: 8),
              HikerRichText(
                text: item.desc!,
                style: TextStyle(fontSize: 12.5, color: theme.hintColor, height: 1.45),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
