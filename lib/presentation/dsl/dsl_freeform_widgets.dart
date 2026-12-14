import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_editorial_theme_scope.dart';

export 'dsl_freeform_lists_and_bars.dart';

/// 自由分栏 Hero 卡（左模糊氛围底 + 左下片名与点状指示器 + 右侧竖版 3:4 锐利海报，对齐 BieCuiLe 首页主视觉）
class DslSplitHeroBanner extends StatefulWidget {
  final DeepNodeDefinition node;
  final List<Map<String, dynamic>> slides;
  final DslActionCallback onTrigger;

  const DslSplitHeroBanner({super.key, required this.node, required this.slides, required this.onTrigger});

  @override
  State<DslSplitHeroBanner> createState() => _DslSplitHeroBannerState();
}

class _DslSplitHeroBannerState extends State<DslSplitHeroBanner> {
  int _idx = 0;
  Timer? _timer;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      final len = widget.slides.length.clamp(0, 6);
      if (mounted && !_paused && len > 1) setState(() => _idx = (_idx + 1) % len);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    final items = widget.slides.take(6).toList();
    if (items.isEmpty) {
      final accent = theme.colorScheme.primary;
      return DslGlassSurface(
        height: isWide ? 228 : 176,
        borderRadius: BorderRadius.circular(20),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: accent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withOpacity(0.24), width: 0.9),
              ),
              child: Icon(Icons.movie_filter_rounded, size: 24, color: accent),
            ),
            const SizedBox(height: 12),
            Text(
              '暂无片单内容',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
            ),
            const SizedBox(height: 4),
            Text(
              '请在「来源 · 资源」配置或切换可用影视源',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: theme.hintColor),
            ),
          ],
        ),
      );
    }

    final safeIdx = _idx.clamp(0, items.length - 1);
    final cur = items[safeIdx];
    final title = '${cur['title'] ?? cur['name'] ?? ''}';
    final badge = '${cur['badge'] ?? cur['subtitle'] ?? ''}'.trim();
    final cover = HikerImageUrl.promoteToUltraHd('${cur['banner'] ?? cur['cover'] ?? cur['pic'] ?? ''}');
    final referer = '${cur['referer'] ?? ''}'.trim();

    return MouseRegion(
      onEnter: (_) => _paused = true,
      onExit: (_) => _paused = false,
      child: TvFocusable(
        scaleMultiplier: 1.01,
        borderRadius: BorderRadius.circular(18),
        onTap: () => widget.onTrigger(
          widget.node.onClick,
          item: cur,
          index: safeIdx,
          event: {'__siblingItems': items},
        ),
        builder: (_, focused) => ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            height: isWide ? 292 : 210,
            decoration: BoxDecoration(
              color: const Color(0xFF231819),
              border: Border.all(color: focused ? theme.colorScheme.primary : theme.dividerColor, width: focused ? 2.0 : 0.8),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cover.isNotEmpty)
                  ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: Transform.scale(scale: 1.15, child: Opacity(opacity: 0.72, child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null))),
                  ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: [Color(0xD9121012), Color(0x8824191A), Color(0x22000000)],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(isWide ? 22 : 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 26 : 20, fontWeight: FontWeight.w800, color: Colors.white)),
                            if (badge.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              DslGlassSurface(
                                forceGlass: true,
                                blurSigma: 12,
                                borderRadius: BorderRadius.circular(999),
                                tintColor: Colors.white.withOpacity(0.14),
                                borderColor: Colors.white.withOpacity(0.24),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                boxShadow: const [],
                                child: Text(
                                  badge,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                                ),
                              ),
                            ],
                            if (items.length > 1) ...[
                              const SizedBox(height: 14),
                              Row(
                                children: List.generate(items.length, (i) {
                                  final active = i == safeIdx;
                                  return GestureDetector(
                                    onTap: () => setState(() => _idx = i),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 180),
                                      margin: const EdgeInsets.only(right: 6),
                                      width: active ? 18 : 6,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: active ? Colors.white : Colors.white.withOpacity(0.4),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 18),
                      AspectRatio(
                        aspectRatio: 0.72,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 18, offset: const Offset(0, 6))],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: DslAtomicAndCards.buildNetworkOrPlaceholderImage(cover, ratio: 0.72, fallbackReferer: referer.isNotEmpty ? referer : null),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 极简高清自由海报卡（无优酷渐变丝带，支持右下角胶囊角标，单层 TvFocusable）
class DslEditorialMediaCard extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final DslActionCallback onTrigger;

  const DslEditorialMediaCard({super.key, required this.node, required this.props, required this.record, required this.index, required this.onTrigger});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = '${props['title'] ?? record['title'] ?? record['name'] ?? '未命名'}';
    final cover = HikerImageUrl.promoteToUltraHd('${props['cover'] ?? record['cover'] ?? record['pic'] ?? ''}');
    final referer = '${props['referer'] ?? record['referer'] ?? ''}'.trim();
    final badge = '${props['badge'] ?? record['badge'] ?? ''}'.trim();
    final isBottomLeft = props['badgePosition'] == 'bottom-left';

    return TvFocusable(
      scaleMultiplier: 1.03,
      borderRadius: BorderRadius.circular(12),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: () => onTrigger(node.onClick, item: record, index: index),
      builder: (_, focused) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DslAtomicAndCards.buildNetworkOrPlaceholderImage(cover, ratio: 0.72, fallbackReferer: referer.isNotEmpty ? referer : null),
                  if (node.onRemove.isNotEmpty)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Tooltip(
                        message: '删除',
                        child: Material(
                          color: Colors.black.withOpacity(0.54),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => onTrigger(node.onRemove, item: record, index: index),
                            child: const Padding(
                              padding: EdgeInsets.all(5),
                              child: Icon(Icons.close_rounded, color: Colors.white, size: 15),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (badge.isNotEmpty)
                    Positioned(
                      bottom: 6,
                      right: isBottomLeft ? null : 6,
                      left: isBottomLeft ? 6 : null,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black.withOpacity(0.66), borderRadius: BorderRadius.circular(6)),
                        child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, fontWeight: focused ? FontWeight.w700 : FontWeight.w500, color: focused ? theme.colorScheme.primary : theme.colorScheme.onSurface),
          ),
        ],
      ),
    );
  }
}

/// 横向可滚动 Rail 滑轨（桌面/TV/移动端同构渲染）
class DslHorizontalRail extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final List<Map> records;
  final DslNodeBuilder buildChild;

  const DslHorizontalRail({super.key, required this.node, required this.props, required this.records, required this.buildChild});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offset = (int.tryParse('${props['offset'] ?? 0}') ?? 0).clamp(0, records.length);
    final afterOffset = offset > 0 ? records.skip(offset).toList() : records;
    final maxItems = int.tryParse('${props['maxItems'] ?? 0}') ?? 0;
    final sliced = maxItems > 0 && afterOffset.length > maxItems ? afterOffset.take(maxItems).toList() : afterOffset;
    final cardW = double.tryParse('${props['cardWidth'] ?? 136}') ?? 136;
    final gap = double.tryParse('${props['gap'] ?? 14}') ?? 14;
    final aspect = DslAtomicAndCards.parseAspectRatio(props['ratio']?.toString(), 0.72);
    final cardH = (cardW / aspect) + 34;

    if (sliced.isEmpty && node.children.isEmpty) {
      return SizedBox(
        height: cardH,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: 6,
          separatorBuilder: (_, __) => SizedBox(width: gap),
          itemBuilder: (_, __) => Container(
            width: cardW,
            decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
          ),
        ),
      );
    }

    final typedSliced = sliced.map((e) => Map<String, dynamic>.from(e)).toList();
    final count = node.itemTemplate != null ? typedSliced.length : node.children.length;
    return SizedBox(
      height: cardH,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: count,
        separatorBuilder: (_, __) => SizedBox(width: gap),
        itemBuilder: (_, idx) => SizedBox(
          width: cardW,
          height: cardH,
          child: node.itemTemplate != null
              ? buildChild(node.itemTemplate!, item: typedSliced[idx], index: idx, siblingItems: typedSliced)
              : buildChild(node.children[idx]),
        ),
      ),
    );
  }
}

/// DataList 响应式列表行：通过比例封顶与省略截断防止超长 trailing/badge 撑满整行或横向溢出。
class DslDataListTile extends StatelessWidget {
  final int index;
  final String coverUrl;
  final String titleText;
  final String subText;
  final String badgeText;
  final String trailingText;
  final bool dense;

  const DslDataListTile({
    super.key,
    required this.index,
    required this.coverUrl,
    required this.titleText,
    required this.subText,
    required this.badgeText,
    required this.trailingText,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasCover = coverUrl.startsWith('http');
    final numAvatar = CircleAvatar(
      radius: 12,
      backgroundColor: theme.colorScheme.primary.withOpacity(0.16),
      child: Text('${index + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
    );
    final leadingWidget = hasCover
        ? ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(coverUrl, width: 42, height: 54, fit: BoxFit.cover, errorBuilder: (_, __, ___) => numAvatar),
          )
        : numAvatar;
    return LayoutBuilder(
      builder: (_, rowC) {
        final maxW = rowC.maxWidth.isFinite ? rowC.maxWidth : 360.0;
        final avail = (maxW - 32.0 - (hasCover ? 42.0 : 24.0) - 14.0).clamp(0.0, double.infinity);
        final trailingCap = (avail * 0.42).clamp(0.0, 180.0);
        final showTrailing = (trailingText.isNotEmpty || badgeText.isNotEmpty) && trailingCap >= 24.0;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 8 : 10),
          child: Row(
            children: [
              leadingWidget,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(titleText, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    if (subText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                    ],
                  ],
                ),
              ),
              if (showTrailing) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: trailingCap),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (trailingText.isNotEmpty)
                        Flexible(
                          child: Text(
                            trailingText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                          ),
                        ),
                      if (trailingText.isNotEmpty && badgeText.isNotEmpty) const SizedBox(width: 8),
                      if (badgeText.isNotEmpty)
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: theme.colorScheme.primary.withOpacity(0.1), borderRadius: BorderRadius.circular(999)),
                            child: Text(
                              badgeText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

