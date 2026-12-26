import 'dart:async';

import 'package:flutter/material.dart';
import '../hiker_image.dart';
import '../tv_focusable_card.dart';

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

class _NativeCarouselRow extends StatefulWidget {
  final Map<String, dynamic> spec;
  final void Function(String url, String title)? onOpenUrl;

  const _NativeCarouselRow({required this.spec, this.onOpenUrl});

  @override
  State<_NativeCarouselRow> createState() => _NativeCarouselRowState();
}

class _NativeCarouselRowState extends State<_NativeCarouselRow> {
  PageController? _controller;
  Timer? _timer;
  int _index = 0;

  String get _style {
    final s = widget.spec['style']?.toString() ?? 'cards';
    return (s == 'banner' || s == 'overlay') ? s : 'cards';
  }

  bool get _portrait => widget.spec['portrait'] == true;

  double get _height {
    final h = widget.spec['height'];
    if (h is num && h > 0) return h.toDouble();
    if (_style == 'banner') return 80;
    if (_style == 'overlay') return 200;
    return 230;
  }

  double get _inset {
    final v = widget.spec['inset'];
    if (v is num && v >= 0) return v.toDouble().clamp(0.0, 24.0);
    return 8;
  }

  List<Map<String, dynamic>> get _items {
    final raw = widget.spec['items'];
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final e in raw) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        if ((m['id']?.toString() ?? '').isNotEmpty) out.add(m);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _ensureController();
    _ensureAutoplay();
  }

  @override
  void didUpdateWidget(covariant _NativeCarouselRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureController();
    if (_style == 'cards') {
      _timer?.cancel();
      _timer = null;
    } else {
      _ensureAutoplay();
    }
  }

  void _ensureController() {
    if (_style != 'cards' && _controller == null) {
      _controller = PageController();
    }
  }

  void _ensureAutoplay() {
    final list = _items;
    final should = _style != 'cards' && list.length > 1 && widget.spec['autoplay'] != false;
    if (!should) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null && _timer!.isActive) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      final items = _items;
      final controller = _controller;
      if (items.length < 2 || controller == null || !controller.hasClients) return;
      final current = _index.clamp(0, items.length - 1);
      if (widget.spec['noLoop'] == true && current >= items.length - 1) return;
      final next = (current + 1) % items.length;
      controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  String _pic(Map<String, dynamic> entry) =>
      NativeWorkshopTile._formatImageUrl(entry['pic']?.toString() ?? '', widget.spec['imageHeaders']);

  double _score(Map<String, dynamic> entry) {
    final v = entry['score'];
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  void _open(Map<String, dynamic> entry) {
    final url = entry['url']?.toString().trim() ?? '';
    if (url.isEmpty || url == 'hiker://empty') return;
    widget.onOpenUrl?.call(url, entry['title']?.toString() ?? '');
  }

  Widget _scoreBadge(double score) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(140),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          score.toStringAsFixed(1),
          style: const TextStyle(color: Color(0xFFFFD16A), fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    if (_style == 'cards') {
      return _buildCards(context, theme, items);
    }
    return _buildPager(context, theme, items);
  }

  Widget _buildPager(BuildContext context, ThemeData theme, List<Map<String, dynamic>> items) {
    final isBanner = _style == 'banner';
    final showOverlayText = _style == 'overlay' || isBanner;
    final inset = _inset;
    final height = _height;
    final controller = _controller ??= PageController();
    final safeIndex = _index.clamp(0, items.length - 1);
    final pager = SizedBox(
      height: height,
      child: PageView.builder(
        controller: controller,
        itemCount: items.length,
        onPageChanged: (i) {
          if (mounted) setState(() => _index = i);
        },
        itemBuilder: (ctx, i) {
          final entry = items[i];
          final pic = _pic(entry);
          final title = entry['title']?.toString().trim() ?? '';
          final blurb = entry['blurb']?.toString().trim() ?? '';
          final score = _score(entry);
          final image = pic.isNotEmpty
              ? HikerImage(
                  imageUrl: pic,
                  width: (MediaQuery.sizeOf(context).width.isFinite
                      ? MediaQuery.sizeOf(context).width
                      : 360.0),
                  height: height.isFinite ? height : 200.0,
                  fit: BoxFit.cover,
                )
              : Container(color: theme.colorScheme.surfaceContainerHigh);
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _open(entry),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(isBanner ? 10 : 14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    image,
                    if (showOverlayText && (title.isNotEmpty || (blurb.isNotEmpty && !isBanner))) ...[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black.withAlpha(160)],
                            stops: const [0.42, 1.0],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: isBanner ? 8 : 14,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (title.isNotEmpty)
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: isBanner ? 13 : 16,
                                  fontWeight: FontWeight.w700,
                                  shadows: const [Shadow(color: Colors.black54, blurRadius: 4)],
                                ),
                              ),
                            if (!isBanner && blurb.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                blurb,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(215),
                                  fontSize: 12,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (score > 0) Positioned(top: 8, right: inset + 8, child: _scoreBadge(score)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (items.length < 2) return pager;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        pager,
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < items.length && i < 12; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == safeIndex ? 14 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == safeIndex
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant.withAlpha(150),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCards(BuildContext context, ThemeData theme, List<Map<String, dynamic>> items) {
    final height = _height;
    final screenW = MediaQuery.sizeOf(context).width;
    final aspect = widget.spec['cardAspect'];
    final portraitPad = widget.spec['portraitPad'];
    double cardW;
    if (portraitPad is num && portraitPad > 0 && portraitPad < 1) {
      cardW = screenW * portraitPad.toDouble();
    } else if (aspect is num && aspect > 0) {
      cardW = height * aspect.toDouble();
    } else if (_portrait) {
      cardW = height * 0.66;
    } else {
      cardW = (screenW * 0.38).clamp(120.0, 170.0);
    }
    final inset = _inset;
    final imageH = (height - 44).clamp(48.0, height);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (ctx, i) {
          final entry = items[i];
          final pic = _pic(entry);
          final title = entry['title']?.toString().trim() ?? '';
          final score = _score(entry);
          return SizedBox(
            width: cardW,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _open(entry),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        pic.isNotEmpty
                            ? HikerImage(
                                imageUrl: pic,
                                width: cardW,
                                height: imageH,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                width: cardW,
                                height: imageH,
                                color: theme.colorScheme.surfaceContainerHigh,
                              ),
                        if (score > 0)
                          Positioned(top: 6, right: 6, child: _scoreBadge(score)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (title.isNotEmpty)
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FloatingCategoriesBar extends StatelessWidget {
  final Map<String, dynamic> spec;
  final void Function(String url, String title)? onOpenUrl;

  const _FloatingCategoriesBar({required this.spec, this.onOpenUrl});

  @override
  Widget build(BuildContext context) {
    final rawGroups = spec['groups'];
    if (rawGroups is! List) return const SizedBox.shrink();
    final groups = <Map<String, dynamic>>[];
    for (final g in rawGroups) {
      if (g is Map) {
        final m = Map<String, dynamic>.from(g);
        final items = m['items'];
        if (items is List && items.isNotEmpty) groups.add(m);
      }
    }
    if (groups.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final rowHeight =
        (spec['rowHeight'] is num ? (spec['rowHeight'] as num).toDouble() : 44.0).clamp(32.0, 64.0);
    final maxHeight =
        (spec['maxHeight'] is num ? (spec['maxHeight'] as num).toDouble() : 220.0).clamp(rowHeight, 400.0);
    final isBottom = spec['position']?.toString() == 'bottom';
    return Padding(
      padding: EdgeInsets.only(top: isBottom ? 0 : 4, bottom: isBottom ? 4 : 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final group in groups) _buildGroup(context, theme, group, rowHeight),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context,
    ThemeData theme,
    Map<String, dynamic> group,
    double rowHeight,
  ) {
    final title = group['title']?.toString().trim() ?? '';
    final selected = group['selected']?.toString() ?? '';
    final rawItems = group['items'];
    if (rawItems is! List) return const SizedBox.shrink();
    final items = <Map<String, dynamic>>[];
    for (final it in rawItems) {
      if (it is Map) items.add(Map<String, dynamic>.from(it));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    final isDark = theme.brightness == Brightness.dark;
    return SizedBox(
      height: rowHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (title.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 88),
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.only(left: title.isEmpty ? 12 : 2, right: 12),
              itemCount: items.length,
              itemBuilder: (ctx, i) {
                final item = items[i];
                final id = item['id']?.toString() ?? '';
                final label = item['title']?.toString().trim() ?? '';
                if (label.isEmpty) return const SizedBox.shrink();
                final isSelected = id == selected;
                final url = (item['actionUrl'] ?? item['url'] ?? '').toString().trim();
                return Padding(
                  padding: const EdgeInsets.only(right: 8, top: 3, bottom: 3),
                  child: TvFocusable(
                    onTap: () {
                      if (isSelected || url.isEmpty || url == 'hiker://empty') return;
                      onOpenUrl?.call(url, label);
                    },
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.03,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? theme.colorScheme.primary
                            : (isDark
                                ? theme.colorScheme.surfaceContainerHigh.withAlpha(150)
                                : theme.colorScheme.surfaceContainerHighest.withAlpha(170)),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outlineVariant.withAlpha(isDark ? 70 : 120),
                        ),
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
