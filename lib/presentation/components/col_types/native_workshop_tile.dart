import 'dart:async';  import 'package:flutter/material.dart'; import '../hiker_image.dart'; import '../tv_focusable_card.dart';
part 'native_workshop_carousel_part.dart';
part 'native_workshop_categories_part.dart';

/// 原生组件工坊 (`extra.nativeView` / `extra.nativeCarousel`) 跨端渲染器
/// 支持：
/// - `movieDetailHeader`（海报详情头部）
/// - `expandableIntro`（可展开剧情简介）
/// - `floatingCategories`（悬浮分类筛选栏，HikerView 原生 overlay 的跨端降级渲染）
/// - `nativeCarousel`（图片轮播 banner/cards/overlay，HikerView 原生 RecyclerView 的跨端降级渲染）
///
/// MINO 等规则用 `getCurrentActivity()` + 反射挂载 HikerView 原生组件；InkFolio 无对应宿主类，
/// 规则侧 mount 失败后会退化为占位/错误文案，这里直接按 extra 里的数据规格用 Flutter 渲染。
class NativeWorkshopTile {
  NativeWorkshopTile._();

  static Widget? buildIfSupported(
    BuildContext context,
    Map<String, dynamic> extra, {
    void Function(String url, String title)? onOpenUrl,
  }) {
    final carouselRaw = extra['nativeCarousel'];
    if (carouselRaw is Map) {
      final carouselSpec = Map<String, dynamic>.from(carouselRaw);
      return _NativeCarouselRow(spec: carouselSpec, onOpenUrl: onOpenUrl);
    }
    final raw = extra['nativeView'];
    if (raw is! Map) return null;
    final spec = Map<String, dynamic>.from(raw);
    final kind = spec['kind']?.toString() ?? '';
    if (kind == 'movieDetailHeader') {
      return _MovieDetailHeaderCard(spec: spec);
    }
    if (kind == 'expandableIntro') {
      return _ExpandableIntroBlock(spec: spec);
    }
    if (kind == 'floatingCategories') {
      return _FloatingCategoriesBar(spec: spec, onOpenUrl: onOpenUrl);
    }
    return null;
  }

  static String _formatImageUrl(String url, dynamic headers) {
    final clean = url.trim();
    if (clean.isEmpty || clean.contains('@Headers=')) return clean;
    if (headers is Map && headers.isNotEmpty) {
      final pairs = headers.entries
          .where((e) => e.value != null && e.value.toString().isNotEmpty)
          .map((e) => '${e.key}:${e.value}')
          .join('@');
      if (pairs.isNotEmpty) return '$clean@Headers={$pairs}';
    }
    return clean;
  }
}

class _MovieDetailHeaderCard extends StatelessWidget {
  final Map<String, dynamic> spec;

  const _MovieDetailHeaderCard({required this.spec});

  @override
  Widget build(BuildContext context) {
    final rawItem = spec['item'];
    if (rawItem is! Map) return const SizedBox.shrink();
    final item = Map<String, dynamic>.from(rawItem);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final title = item['title']?.toString().trim() ?? '';
    if (title.isEmpty) return const SizedBox.shrink();

    final original = item['original']?.toString().trim() ?? '';
    final cover = NativeWorkshopTile._formatImageUrl(
      item['cover']?.toString() ?? '',
      spec['imageHeaders'],
    );
    final scoreNum = item['score'] is num ? (item['score'] as num).toDouble() : 0.0;
    final meta = item['meta']?.toString().trim() ?? '';
    final director = item['director']?.toString().trim() ?? '';
    final actors = item['actors']?.toString().trim() ?? '';
    final actorLabel = item['actorLabel']?.toString().trim() ?? '主演';
    final tags = (item['tags'] is List)
        ? (item['tags'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHigh.withAlpha(140)
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant.withAlpha(isDark ? 70 : 110)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cover.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: HikerImage(
                imageUrl: cover,
                width: 104,
                height: 146,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (scoreNum > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withAlpha(26),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          scoreNum.toStringAsFixed(1),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (original.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    original,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
                  ),
                ],
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    meta,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in tags.take(6))
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest.withAlpha(isDark ? 120 : 170),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ],
                if (director.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '导演：$director',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
                  ),
                ],
                if (actors.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    '$actorLabel：$actors',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandableIntroBlock extends StatefulWidget {
  final Map<String, dynamic> spec;

  const _ExpandableIntroBlock({required this.spec});

  @override
  State<_ExpandableIntroBlock> createState() => _ExpandableIntroBlockState();
}

class _ExpandableIntroBlockState extends State<_ExpandableIntroBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final rawItem = widget.spec['item'];
    final text = rawItem is Map ? (rawItem['text']?.toString().trim() ?? '') : '';
    if (text.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final title = widget.spec['title']?.toString().trim() ?? '剧情简介';
    final previewLines = widget.spec['previewLines'] is num
        ? (widget.spec['previewLines'] as num).toInt().clamp(1, 12)
        : 3;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant.withAlpha(90)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    _expanded ? '收起' : '展开',
                    style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            text,
            maxLines: _expanded ? null : previewLines,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.5, color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

