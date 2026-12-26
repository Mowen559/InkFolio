import 'package:flutter/material.dart';
import '../../../components/media_detail_primitives.dart';
import '../../../theme/deep_ui_primitives.dart';
import '../../../theme/deep_ui_tokens.dart';

/// 展示与媒体组：海报 / 列表与列表项 / 媒体与详情。
class GalleryMediaSections {
  GalleryMediaSections._();

  static Widget buildPosterSection(DeepUiTokens t) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _posterCard(t, '竖版 2:3', '9.2', 102, 142, '4K 杜比'),
        _posterCard(t, '横版 16:9', '8.8', 186, 108, '更新至 12 集'),
        _posterCard(t, '方图 1:1', '9.5', 108, 108, '无损母带'),
      ],
    );
  }

  static Widget _posterCard(
    DeepUiTokens t,
    String title,
    String score,
    double width,
    double height,
    String badge,
  ) {
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: width,
            height: height,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(t.radiusCard),
              border: Border.all(color: t.borderSubtle, width: 0.9),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(t.surfaceSubtle, t.accent, 0.24)!,
                  Color.lerp(t.bg, t.secondaryAccent, 0.22)!,
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SharedStatusPill(label: badge, color: t.accent, filled: true),
                    const Spacer(),
                  ],
                ),
                const Spacer(),
                Text(score, style: DeepTypography.numeric(t, size: 13, weight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: DeepTypography.caption(t, color: t.textPrimary)),
        ],
      ),
    );
  }

  static Widget buildListSection(DeepUiTokens t) {
    final rows = [
      (icon: Icons.play_circle_outline_rounded, title: '继续观看 · 第 04 集', sub: '剩余 18 分钟 · 高清 1080P', trailing: '续播'),
      (icon: Icons.folder_outlined, title: '本地媒体目录', sub: '已扫描 128 个文件 · 刚更新', trailing: '打开'),
      (icon: Icons.tune_rounded, title: '默认播放偏好', sub: '硬解优先 · 自动跳过片头片尾', trailing: '配置'),
    ];
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, color: t.borderSubtle),
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: t.accentSoft,
                borderRadius: BorderRadius.circular(t.radiusMd),
              ),
              child: Icon(rows[i].icon, size: 19, color: t.accent),
            ),
            title: Text(rows[i].title, style: DeepTypography.title(t, size: 13.5)),
            subtitle: Text(rows[i].sub, style: DeepTypography.caption(t)),
            trailing: SharedStatusPill(label: rows[i].trailing),
          ),
        ],
      ],
    );
  }

  static Widget buildMediaDetailSection(DeepUiTokens t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(t.radiusLg),
          child: SizedBox(
            height: 132,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [t.accent.withOpacity(0.45), t.secondaryAccent.withOpacity(0.35)],
                    ),
                  ),
                ),
                const DetailBackdropScrim(),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        width: 66,
                        height: 92,
                        decoration: BoxDecoration(
                          color: t.surfaceElevated,
                          borderRadius: BorderRadius.circular(t.radiusMd),
                          border: Border.all(color: t.borderSubtle),
                        ),
                        child: Icon(Icons.movie_filter_rounded, color: t.accent, size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('详情主视觉羽化（融合底色）', style: DeepTypography.title(t, size: 15)),
                            const SizedBox(height: 6),
                            const Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                SharedStatusPill(label: '多线 · 5', icon: Icons.bolt_rounded),
                                SharedStatusPill(label: '9.1 分', icon: Icons.star_rounded),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(width: 96, height: 38, child: SharedEpisodeTile(label: '第 01 集')),
            SizedBox(width: 96, height: 38, child: SharedEpisodeTile(label: '第 02 集', isResumed: true)),
            SizedBox(width: 96, height: 38, child: SharedEpisodeTile(label: '第 03 集', isPlaying: true)),
            SizedBox(width: 96, height: 38, child: SharedEpisodeTile(label: '第 04 集', isOpening: true)),
          ],
        ),
      ],
    );
  }
}
