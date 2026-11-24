import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_embedded_webview.dart';
import '../tv_focusable_card.dart';

/// 媒体与内嵌 Web 容器组件构建器 (MediaWebviewTile)
///
/// 专职负责：
/// 1. video 原生起播占位卡；
/// 2. x5_webview_single 动态自适应视口高度计算 (screen, screen-xxx, 100%, float, 显式像素)；
/// 3. 内嵌 WebView 与原生多媒体嗅探起播通道挂载。
class MediaWebviewTile {
  /// 构建视频流媒体占位横幅卡片
  static Widget buildMediaBannerPlaceholder(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [
                    theme.colorScheme.surfaceVariant.withOpacity(0.4),
                    theme.colorScheme.surface.withOpacity(0.6),
                  ]
                : [
                    theme.colorScheme.primaryContainer.withOpacity(0.25),
                    theme.colorScheme.surface,
                  ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.18),
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.play_circle_fill_rounded, color: theme.colorScheme.primary, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: item.title.isNotEmpty ? item.title : '开始播放媒体',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.url != null && item.url!.isNotEmpty ? item.url! : (item.desc ?? '原生流媒体极速起播'),
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant.withOpacity(0.8),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '播放',
                    style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(width: 2),
                  Icon(Icons.arrow_forward_ios_rounded, color: Colors.white, size: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 解析海阔视界内嵌网页 (x5_webview_single) 的动态自适应高度
  /// 支持 screen, screen-xxx (如 screen-150), 100%, float, 以及显式数字高度与 extra.height
  static double resolveWebviewItemHeight(BuildContext context, RuleItem item) {
    final screenHeight = MediaQuery.of(context).size.height;
    final isDesktopOrLarge = screenHeight >= 700;

    // 1. 优先检查 extra.height
    if (item.extra['height'] != null) {
      final eh = double.tryParse(item.extra['height'].toString().replaceAll('px', '').replaceAll('dp', ''));
      if (eh != null && eh > 0) {
        return math.min(eh, 1600.0);
      }
    }

    // 2. 解析 desc 表达式
    if (item.desc != null && item.desc!.isNotEmpty) {
      final parts = item.desc!.split('&&');

      // 2.1 优先解析 screen / screen-xxx 视口表达式
      final screenRegex = RegExp(r'^screen(?:-(\d+))?$', caseSensitive: false);
      for (final part in parts) {
        final p = part.trim();
        final match = screenRegex.firstMatch(p);
        if (match != null) {
          final offsetStr = match.group(1);
          final offset = offsetStr != null ? double.tryParse(offsetStr) ?? 0.0 : 0.0;
          final deduction = offset > 0 ? offset : (isDesktopOrLarge ? 90.0 : 60.0);
          final computed = screenHeight - deduction - 24.0;
          final minBound = isDesktopOrLarge
              ? math.min(680.0, screenHeight - 60.0)
              : math.min(480.0, screenHeight - 40.0);
          return math.max(computed, minBound);
        }
      }

      // 2.2 显式全屏/弹性关键字 (100%, float, full, flex, -1, fill)
      for (final part in parts) {
        final p = part.trim().toLowerCase();
        if (p == '100%' || p == 'float' || p == 'full' || p == 'flex' || p == '-1' || p == 'fill') {
          final deduction = isDesktopOrLarge ? 90.0 : 60.0;
          final computed = screenHeight - deduction - 20.0;
          final minBound = isDesktopOrLarge
              ? math.min(680.0, screenHeight - 60.0)
              : math.min(500.0, screenHeight - 40.0);
          return math.max(computed, minBound);
        }
      }

      // 2.3 desc 中的纯数字高度 (如 500, 40, 40px)
      for (final part in parts) {
        final p = part.trim().toLowerCase().replaceAll('px', '').replaceAll('dp', '');
        final parsed = double.tryParse(p);
        if (parsed != null && parsed >= 10 && parsed <= 1600) {
          return parsed;
        }
      }
    }

    // 3. 智能语义兜底判断：
    final titleLower = item.title.trim().toLowerCase();
    final urlLower = (item.url ?? '').trim().toLowerCase();

    // 优先识别轮播/幻灯片/播单横幅组件 (如热门播单、推荐轮播图等)，按 16:9 / 2:1 黄金视觉高度呈现
    final isCarouselOrBanner = titleLower.contains('轮播') ||
        titleLower.contains('播单') ||
        titleLower.contains('幻灯') ||
        titleLower.contains('推荐') ||
        titleLower.contains('banner') ||
        titleLower.contains('slider') ||
        urlLower.contains('swiper') ||
        urlLower.contains('carousel') ||
        urlLower.contains('slide');

    if (isCarouselOrBanner) {
      return isDesktopOrLarge ? 280.0 : 210.0;
    }

    // 若明确为分类/导航/菜单/标签微型组件，在未明确指定高度时按紧凑高度保底
    final isCompactNav = titleLower.contains('分类') ||
        titleLower.contains('导航') ||
        titleLower.contains('菜单') ||
        titleLower.contains('标签');

    if (isCompactNav) {
      return isDesktopOrLarge ? 56.0 : 48.0;
    }

    // 4. 普通整页内嵌网页兜底安全保护
    return isDesktopOrLarge
        ? math.min(680.0, screenHeight - 60.0)
        : math.min(480.0, screenHeight - 40.0);
  }

  /// 构建内嵌 WebView 卡片 (x5_webview_single)
  static Widget buildEmbeddedWebviewItem(
    BuildContext context,
    RuleItem item,
    Function(String streamUrl)? onPlayMedia,
  ) {
    final rawDesc = (item.desc ?? '').trim();
    if (rawDesc == '0' || item.extra['height'] == '0' || item.extra['height'] == 0) {
      return const SizedBox.shrink();
    }
    final itemHeight = resolveWebviewItemHeight(context, item);

    final rawUrl = (item.url ?? '').trim();
    // 只要有有效链接 (http/https/data:/file://) 或内联 HTML 或声明了 extra['js'] / extra['html']，均渲染真实 WebView
    final hasHtmlOrJs = (item.extra['html'] != null && item.extra['html'].toString().isNotEmpty) ||
        (item.extra['js'] != null && item.extra['js'].toString().isNotEmpty);
    if (rawUrl.isEmpty && !hasHtmlOrJs) {
      return buildMediaBannerPlaceholder(context, item, () {});
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final isWideScreen = screenWidth >= 600;

    Widget webviewWidget = HikerEmbeddedWebview(
      url: rawUrl,
      height: itemHeight,
      ruleTitle: item.title,
      extra: item.extra,
      onMediaDetected: onPlayMedia,
      showToolbar: false,
    );

    if (isWideScreen) {
      webviewWidget = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: webviewWidget,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: webviewWidget,
    );
  }
}
