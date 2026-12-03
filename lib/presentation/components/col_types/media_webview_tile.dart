import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_embedded_webview.dart';
import '../hiker_banner_carousel.dart';
import '../tv_focusable_card.dart';
import '../webview/embedded_webview_content_resolver.dart';
import 'hero_poster_banner_tile.dart';

/// 媒体与内嵌 Web 容器组件构建器 (MediaWebviewTile)
///
/// 专职负责：
/// 1. `video` 流媒体占位播放卡片；
/// 2. `x5_webview_single` 内嵌网页（支持 screen-150 / 100% / float 高度自适应、SlideX 轮播与海报拦截）。
class MediaWebviewTile {
  @visibleForTesting
  static Widget Function(BuildContext context, RuleItem item, double height)? debugWebviewBuilderOverride;

  @visibleForTesting
  static bool Function(String url)? debugLocalHtmlExistsOverride;

  /// 判定 `x5_webview_single` 是否指向缺失的本地 `hiker://files/*.html` 挂件
  static bool isMissingLocalHtmlWidget(RuleItem item) {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.isEmpty) return false;
    final cleanUrl = rawUrl.split('?').first.split('#').first.toLowerCase();
    final isLocalHtml = (rawUrl.startsWith('hiker://files/') || rawUrl.startsWith('file://')) &&
        (cleanUrl.endsWith('.html') || cleanUrl.endsWith('.htm'));
    if (!isLocalHtml) return false;
    final hasInline = (item.extra['html'] != null && item.extra['html'].toString().isNotEmpty) ||
        (item.extra['js'] != null && item.extra['js'].toString().isNotEmpty);
    if (hasInline) return false;
    final exists = debugLocalHtmlExistsOverride != null
        ? debugLocalHtmlExistsOverride!(rawUrl)
        : EmbeddedWebviewContentResolver.resolveLocalFileContent(rawUrl) != null;
    return !exists;
  }

  /// 构建流媒体播放占位横幅 (video)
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
                    theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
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
        final match = screenRegex.firstMatch(part.trim());
        if (match != null) {
          final offset = match.group(1) != null ? (double.tryParse(match.group(1)!) ?? 0.0) : 0.0;
          final deduction = offset > 0 ? offset : (isDesktopOrLarge ? 90.0 : 60.0);
          final computed = screenHeight - deduction - 24.0;
          final minBound = isDesktopOrLarge
              ? math.min(680.0, screenHeight - 60.0)
              : math.min(480.0, screenHeight - 40.0);
          return math.max(computed, minBound);
        }
      }

      // 2.2 优先提取 desc 中的显式像素高度 (如 float&&255, list&&240, 500, 40px)，防止 float&&255 被误判为全屏并在起播后坍塌上拉
      for (final part in parts) {
        final parsed = double.tryParse(part.trim().toLowerCase().replaceAll('px', '').replaceAll('dp', ''));
        if (parsed != null && parsed >= 10 && parsed <= 1600) {
          return parsed;
        }
      }

      // 2.3 未携带显式数值的全屏/弹性关键字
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
    }

    // 3. 智能语义兜底判断
    final titleLower = item.title.trim().toLowerCase();
    final urlLower = (item.url ?? '').trim().toLowerCase();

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
      return isDesktopOrLarge ? 320.0 : 230.0;
    }

    final isCompactNav = titleLower.contains('分类') ||
        titleLower.contains('导航') ||
        titleLower.contains('菜单') ||
        titleLower.contains('标签');

    if (isCompactNav) {
      return isDesktopOrLarge ? 56.0 : 48.0;
    }

    return isDesktopOrLarge
        ? math.min(680.0, screenHeight - 60.0)
        : math.min(480.0, screenHeight - 40.0);
  }

  static bool _isPosterBanner(RuleItem item, String rawUrl) {
    final decodedUrl = HeroPosterBannerTile.safeDecodePercent(rawUrl);
    return decodedUrl.contains('二级X5样式') ||
        rawUrl.contains('%E4%BA%8C%E7%BA%A7X5%E6%A0%B7%E5%BC%8F') ||
        decodedUrl.contains('haibao') ||
        decodedUrl.contains('header.html') ||
        decodedUrl.contains('dzHouse') ||
        decodedUrl.contains('weisyr') ||
        item.extra['id'] == 'detailid' ||
        item.extra['id'] == 'x5新样式' ||
        item.extra['isPosterBanner'] == true ||
        (item.desc != null && item.desc!.contains('list&&'));
  }

  /// 判定条目是否应以跨容器全宽贴边形式渲染真实内嵌 WebView（排除 SlideX 轮播、海报拦截与 0 高度占位）
  static bool isFullBleedWebviewItem(RuleItem item) {
    if (item.colType != ArticleColType.x5WebviewSingle) return false;
    final rawDesc = (item.desc ?? '').trim();
    if (rawDesc == '0' || item.extra['height'] == '0' || item.extra['height'] == 0) return false;
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.contains('SlideX.html') || item.extra['slides'] is List) return false;
    if (_isPosterBanner(item, rawUrl) && HeroPosterBannerTile.extractPosterItemFromWebUrl(item, rawUrl) != null) {
      return false;
    }
    final hasHtmlOrJs = (item.extra['html'] != null && item.extra['html'].toString().isNotEmpty) ||
        (item.extra['js'] != null && item.extra['js'].toString().isNotEmpty);
    if (isMissingLocalHtmlWidget(item)) return false;
    return rawUrl.isNotEmpty || hasHtmlOrJs;
  }

  /// 构建内嵌 X5 WebView 容器
  static Widget buildEmbeddedWebviewItem(
    BuildContext context,
    RuleItem item,
    Function(String streamUrl)? onPlayMedia, {
    void Function(RuleItem item)? onItemTap,
  }) {
    final rawDesc = (item.desc ?? '').trim();
    if (rawDesc == '0' || item.extra['height'] == '0' || item.extra['height'] == 0) {
      return const SizedBox.shrink();
    }
    final itemHeight = resolveWebviewItemHeight(context, item);

    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.contains('SlideX.html') || item.extra['slides'] is List) {
      final rawSlides = item.extra['slides'];
      if (rawSlides is List && rawSlides.isNotEmpty) {
        return HikerBannerCarousel(
          item: item,
          onItemClick: onItemTap ?? (it) {},
          onPlayMedia: onPlayMedia,
        );
      }
      return const SizedBox.shrink();
    }

    if (_isPosterBanner(item, rawUrl)) {
      final posterItem = HeroPosterBannerTile.extractPosterItemFromWebUrl(item, rawUrl);
      if (posterItem != null) {
        return HeroPosterBannerTile.buildLargeHeroPosterBanner(context, posterItem, () {});
      }
    }

    final hasHtmlOrJs = (item.extra['html'] != null && item.extra['html'].toString().isNotEmpty) ||
        (item.extra['js'] != null && item.extra['js'].toString().isNotEmpty);
    if (isMissingLocalHtmlWidget(item)) {
      if (item.title.trim().isNotEmpty || (item.picUrl ?? '').trim().isNotEmpty) {
        return buildMediaBannerPlaceholder(context, item, () => onItemTap?.call(item));
      }
      return const SizedBox.shrink();
    }
    if (rawUrl.isEmpty && !hasHtmlOrJs) {
      return buildMediaBannerPlaceholder(context, item, () {});
    }

    final isWideScreen = MediaQuery.of(context).size.width >= 600;
    Widget webviewWidget = debugWebviewBuilderOverride != null
        ? EmbeddedWebviewCardFrame(height: itemHeight, child: debugWebviewBuilderOverride!(context, item, itemHeight))
        : HikerEmbeddedWebview(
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
          constraints: const BoxConstraints(maxWidth: 1200),
          child: webviewWidget,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: webviewWidget,
    );
  }
}
