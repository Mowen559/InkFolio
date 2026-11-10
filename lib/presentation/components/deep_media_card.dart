import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../core/device/device_profile.dart';
import 'tv_focusable_card.dart';
import 'hiker_rich_text.dart';

/// DeepCloud 2.0 跨端自适应媒体卡片
///
/// 特性支持：
/// 1. 【PC 桌面端】：鼠标悬停平滑上浮、景深阴影微动效、快捷播放覆盖层；
/// 2. 【TV 电视端】：遥控器焦点高亮外轮廓、1.06x 空间缩放、遥控器 OK 键直接起播；
/// 3. 【移动/Pad 端】：触控波纹反馈、动态角标与标签。
class DeepMediaCard extends StatefulWidget {
  final DeepMediaItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double aspectRatio;

  const DeepMediaCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.aspectRatio = 0.72, // 经典 3:4 电影海报黄金比例
  });

  @override
  State<DeepMediaCard> createState() => _DeepMediaCardState();
}

class _DeepMediaCardState extends State<DeepMediaCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    // 卡片内容主体
    Widget cardContent = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      transform: _isHovered && !isTv
          ? Matrix4.translationValues(0.0, -4.0, 0.0)
          : Matrix4.identity(),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isHovered && !isTv
              ? theme.colorScheme.primary.withOpacity(0.5)
              : (isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.06)),
          width: _isHovered && !isTv ? 1.5 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(
              _isHovered ? (isDark ? 0.35 : 0.12) : (isDark ? 0.18 : 0.04),
            ),
            blurRadius: _isHovered ? 14 : 6,
            offset: Offset(0, _isHovered ? 6 : 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 封面海报图层
          AspectRatio(
            aspectRatio: widget.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. 海报主图
                widget.item.cover != null && widget.item.cover!.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: widget.item.cover!,
                        fit: BoxFit.cover,
                        placeholder: (ctx, url) => Container(
                          color: theme.colorScheme.surfaceVariant.withOpacity(0.25),
                          child: const Center(
                            child: Icon(Icons.movie_outlined, size: 28, color: Colors.grey),
                          ),
                        ),
                        errorWidget: (ctx, url, error) => Container(
                          color: theme.colorScheme.surfaceVariant.withOpacity(0.25),
                          child: const Center(
                            child: Icon(Icons.broken_image_outlined, size: 28, color: Colors.grey),
                          ),
                        ),
                      )
                    : Container(
                        color: theme.colorScheme.surfaceVariant.withOpacity(0.25),
                        child: Center(
                          child: Icon(
                            widget.item.layoutIntent == DeepLayoutIntent.landscapeGrid
                                ? Icons.smart_display_outlined
                                : Icons.movie_outlined,
                            size: 32,
                            color: theme.hintColor.withOpacity(0.5),
                          ),
                        ),
                      ),

                // 2. 底部暗色渐变（增强文字可读性）
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.65, 1.0],
                      ),
                    ),
                  ),
                ),

                // 3. 右上角徽章/评分
                if (widget.item.badge != null && widget.item.badge!.isNotEmpty)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white.withOpacity(0.2), width: 0.5),
                      ),
                      child: Text(
                        widget.item.badge!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                // 4. PC 鼠标悬停播放浮层图标
                if (_isHovered && !isTv)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withOpacity(0.25),
                      child: Center(
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withOpacity(0.9),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: theme.colorScheme.primary.withOpacity(0.4),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 标题与副标题描述
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HikerRichText(
                  text: widget.item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _isHovered && !isTv
                        ? theme.colorScheme.primary
                        : theme.textTheme.bodyMedium?.color,
                  ),
                ),
                if (widget.item.description != null && widget.item.description!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  HikerRichText(
                    text: widget.item.description!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.hintColor,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    // TV 端包装遥控器寻焦
    if (isTv) {
      return TvFocusable(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        borderRadius: BorderRadius.circular(12),
        scaleMultiplier: 1.06,
        focusBorderColor: theme.colorScheme.primary,
        child: cardContent,
      );
    }

    // PC 桌面端包装鼠标区域
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: cardContent,
      ),
    );
  }
}
