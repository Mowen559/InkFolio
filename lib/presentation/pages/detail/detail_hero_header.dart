import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_image.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';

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
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlayFirstEpisode;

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
    required this.onToggleFavorite,
    required this.onPlayFirstEpisode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面图
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 105,
                  height: 145,
                  child: HikerImage(
                    imageUrl: item.img,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              // 标题、来源与简介
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HikerRichText(
                      text: item.title,
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        rule.title,
                        style: TextStyle(
                            fontSize: 11, color: theme.colorScheme.primary),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (item.desc != null && item.desc!.isNotEmpty)
                      HikerRichText(
                        text: item.desc!,
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 播放主行动按钮行
          Row(
            children: [
              Expanded(
                child: TvFocusable(
                  onTap: isOpeningMedia ? null : onPlayFirstEpisode,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: isOpeningMedia && openingEpisodeIndex == 0
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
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
                      isOpeningMedia && openingEpisodeIndex == 0
                          ? '正在解析起播...'
                          : (isNovel
                              ? (episodes.isNotEmpty ? '立即阅读 第一章' : '立即开始阅读')
                              : (isComic
                                  ? (episodes.isNotEmpty
                                      ? '立即阅览 第一话'
                                      : '立即开始阅览')
                                  : (isAudio
                                      ? (episodes.isNotEmpty
                                          ? '立即收听 第一集'
                                          : '立即开始收听')
                                      : (episodes.isNotEmpty
                                          ? '立即播放 第一集'
                                          : '立即开始播放')))),
                    ),
                    onPressed: isOpeningMedia ? null : onPlayFirstEpisode,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              TvFocusable(
                onTap: onToggleFavorite,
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
            ],
          ),
        ],
      ),
    );
  }
}
