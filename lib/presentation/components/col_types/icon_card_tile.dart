import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../tv_focusable_card.dart';

/// 语义图标元数据封装
class SemanticIconInfo {
  final IconData icon;
  final List<Color> gradientColors;
  const SemanticIconInfo(this.icon, this.gradientColors);
}

/// 图标与头像卡片构建器 (IconCardTile)
///
/// 专职负责：
/// 1. icon_2, icon_3, icon_4, icon_5 圆形与方头网格图标；
/// 2. icon_1_search 搜索导向单行胶囊卡；
/// 3. avatar, text_icon 个人中心与头像信息卡；
/// 4. 语义图标智能映射与渐变色彩萃取。
class IconCardTile {
  /// 语义图标智能识别辅助
  static SemanticIconInfo resolveSemanticIcon(RuleItem item) {
    final text = '${item.title} ${item.desc ?? ''} ${item.img ?? ''} ${item.picUrl ?? ''}'.toLowerCase();

    if (text.contains('search') || text.contains('搜索') || text.contains('精准') || text.contains('查找')) {
      return const SemanticIconInfo(
        Icons.search_rounded,
        [Color(0xFF2979FF), Color(0xFF1565C0)],
      );
    }
    if (text.contains('cloud') || text.contains('阿里') || text.contains('网盘') || text.contains('云盘') || text.contains('夸克')) {
      return const SemanticIconInfo(
        Icons.cloud_outlined,
        [Color(0xFF00B0FF), Color(0xFF00838F)],
      );
    }
    if (text.contains('fire') || text.contains('热搜') || text.contains('榜') || text.contains('热门') || text.contains('火')) {
      return const SemanticIconInfo(
        Icons.local_fire_department_rounded,
        [Color(0xFFFF6D00), Color(0xFFDD2C00)],
      );
    }
    if (text.contains('setting') || text.contains('设置') || text.contains('模式') || text.contains('管理') || text.contains('选项')) {
      return const SemanticIconInfo(
        Icons.tune_rounded,
        [Color(0xFF7C4DFF), Color(0xFF512DA8)],
      );
    }
    if (text.contains('history') || text.contains('历史') || text.contains('足迹') || text.contains('记录')) {
      return const SemanticIconInfo(
        Icons.history_rounded,
        [Color(0xFF00BFA5), Color(0xFF00796B)],
      );
    }
    if (text.contains('user') || text.contains('我的') || text.contains('账号') || text.contains('个人') || text.contains('作者')) {
      return const SemanticIconInfo(
        Icons.person_outline_rounded,
        [Color(0xFFAB47BC), Color(0xFF6A1B9A)],
      );
    }
    if (text.contains('movie') || text.contains('film') || text.contains('video') || text.contains('影视') || text.contains('电影') || text.contains('剧') || text.contains('播放')) {
      return const SemanticIconInfo(
        Icons.movie_filter_rounded,
        [Color(0xFF4F46E5), Color(0xFF4338CA)],
      );
    }
    if (text.contains('book') || text.contains('novel') || text.contains('read') || text.contains('小说') || text.contains('书') || text.contains('漫画')) {
      return const SemanticIconInfo(
        Icons.menu_book_rounded,
        [Color(0xFF0EA5E9), Color(0xFF0284C7)],
      );
    }
    if (text.contains('music') || text.contains('audio') || text.contains('音乐') || text.contains('听书') || text.contains('歌')) {
      return const SemanticIconInfo(
        Icons.headphones_rounded,
        [Color(0xFFEC4899), Color(0xFFBE185D)],
      );
    }
    if (text.contains('star') || text.contains('fav') || text.contains('收藏') || text.contains('喜欢')) {
      return const SemanticIconInfo(
        Icons.star_rounded,
        [Color(0xFFF59E0B), Color(0xFFD97706)],
      );
    }
    if (text.contains('download') || text.contains('缓存') || text.contains('下载')) {
      return const SemanticIconInfo(
        Icons.download_rounded,
        [Color(0xFF10B981), Color(0xFF059669)],
      );
    }
    if (text.contains('refresh') || text.contains('刷新') || text.contains('更新')) {
      return const SemanticIconInfo(
        Icons.refresh_rounded,
        [Color(0xFF06B6D4), Color(0xFF0891B2)],
      );
    }
    if (text.contains('home') || text.contains('首页') || text.contains('主页')) {
      return const SemanticIconInfo(
        Icons.home_rounded,
        [Color(0xFF6366F1), Color(0xFF4F46E5)],
      );
    }

    return const SemanticIconInfo(
      Icons.apps_rounded,
      [Color(0xFF3F51B5), Color(0xFF1A237E)],
    );
  }

  /// 构建图标网格项 (icon_2, icon_3, icon_4, icon_4_card, icon_small_4, icon_5, icon_5_no_crop)
  static Widget buildIconCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rawImg = item.img ?? '';
    final hasValidHttpImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');
    final semanticInfo = resolveSemanticIcon(item);

    final colType = item.colType;
    final isCard = colType == ArticleColType.icon4Card;
    final isSmall = colType == ArticleColType.icon3Small ||
        colType == ArticleColType.icon4Small ||
        colType == ArticleColType.icon4RoundSmall;
    final isRound = colType == ArticleColType.icon2Round ||
        colType == ArticleColType.icon3RoundFill ||
        colType == ArticleColType.icon4Round ||
        colType == ArticleColType.icon4RoundSmall;
    final isNoCrop = colType == ArticleColType.icon5NoCrop;

    final double boxSize = isSmall ? 36 : 48;
    final double iconSize = isSmall ? 18 : 24;
    final iconContent = hasValidHttpImg
        ? HikerImage(
            imageUrl: rawImg,
            fit: isNoCrop ? BoxFit.contain : BoxFit.cover,
            errorWidget: Icon(semanticInfo.icon, color: theme.colorScheme.primary, size: iconSize),
          )
        : Icon(semanticInfo.icon, color: theme.colorScheme.primary, size: iconSize);

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(isCard ? 14 : 16),
        scaleMultiplier: 1.06,
        child: Container(
          width: double.infinity,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(vertical: isSmall ? 5 : 8, horizontal: isSmall ? 2 : 4),
          decoration: isCard
              ? BoxDecoration(
                  color: theme.cardColor.withOpacity(isDark ? 0.88 : 0.96),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
                    width: 0.7,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                )
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: boxSize,
                height: boxSize,
                decoration: BoxDecoration(
                  shape: isRound ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: isRound ? null : BorderRadius.circular(isSmall ? 10 : 14),
                  gradient: !hasValidHttpImg
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            theme.colorScheme.primary.withOpacity(isDark ? 0.16 : 0.12),
                            theme.colorScheme.primary.withOpacity(isDark ? 0.06 : 0.04),
                          ],
                        )
                      : null,
                  color: hasValidHttpImg
                      ? theme.colorScheme.surfaceContainerHighest.withOpacity(isCard ? 0.35 : 0.45)
                      : null,
                ),
                foregroundDecoration: BoxDecoration(
                  shape: isRound ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: isRound ? null : BorderRadius.circular(isSmall ? 10 : 14),
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
                    width: 0.7,
                  ),
                ),
                child: isRound
                    ? ClipOval(child: iconContent)
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(isSmall ? 10 : 14),
                        child: iconContent,
                      ),
              ),
              SizedBox(height: isSmall ? 5 : 7),
              HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: isSmall ? 11 : 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建搜索胶囊条 (icon_1_search)
  static Widget buildIconSearchCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rawImg = item.img ?? '';
    final hasValidImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.36 : 0.48),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
            width: 0.7,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primary.withOpacity(0.1),
              ),
              child: ClipOval(
                child: hasValidImg
                    ? HikerImage(imageUrl: rawImg, fit: BoxFit.cover)
                    : Icon(Icons.search_rounded, size: 20, color: theme.colorScheme.primary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }

  /// 构建单行头像/图标文本卡片 (avatar / text_icon，严格对齐海阔 item_avatar / item_text_icon 横排)
  static Widget buildAvatarCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final rawImg = item.img ?? '';
    final hasValidImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');
    final isRightIcon = item.colType == ArticleColType.textIcon;
    final hasDesc = !isRightIcon && item.desc != null && item.desc!.trim().isNotEmpty;
    final semanticInfo = resolveSemanticIcon(item);

    final isDark = theme.brightness == Brightness.dark;
    final avatarBox = Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.55),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.06),
          width: 0.7,
        ),
      ),
      child: ClipOval(
        child: hasValidImg
            ? HikerImage(
                imageUrl: rawImg,
                fit: BoxFit.cover,
                errorWidget: Icon(semanticInfo.icon, size: 16, color: theme.colorScheme.primary),
              )
            : Icon(semanticInfo.icon, size: 16, color: theme.colorScheme.primary),
      ),
    );

    final titleWidget = Expanded(
      child: HikerRichText(
        text: item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
    );

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.01,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxDescWidth = constraints.hasBoundedWidth
                ? math.min(160.0, math.max(32.0, constraints.maxWidth * 0.42))
                : 160.0;
            return Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(vertical: 10, horizontal: isRightIcon ? 14 : 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: isRightIcon
                    ? [
                        titleWidget,
                        const SizedBox(width: 12),
                        avatarBox,
                      ]
                    : [
                        avatarBox,
                        const SizedBox(width: 10),
                        titleWidget,
                        if (hasDesc) ...[
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: maxDescWidth),
                            child: Text(
                              HikerRichText.getPlainText(item.desc!),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13.5, color: theme.hintColor),
                            ),
                          ),
                        ],
                      ],
              ),
            );
          },
        ),
      ),
    );
  }
}
