import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../components/hiker_image.dart';
import '../components/tv_focus_navigation.dart';
import '../components/tv_focus_reveal.dart';
import '../components/tv_focusable_card.dart';

/// 对标国内主流视频客户端（优酷/爱奇艺 PC 端）的 5 列 16:10 横版联动剧照坞。
/// 悬停或 TV 遥控器聚焦卡片即实时切换上方巨幕背景，零虚假广告/VIP/热播角标。
class DslHeroShowcaseDock extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final int safeIdx;
  final int startOffset;
  final int visibleCount;
  final List<FocusNode> dockFocusNodes;
  final FocusNode playBtnFocusNode;
  final VoidCallback? onJumpLeftSidebar;
  final ValueChanged<int> onSelectIndex;
  final void Function(Map<String, dynamic> item, int index) onTapItem;

  const DslHeroShowcaseDock({
    super.key,
    required this.items,
    required this.safeIdx,
    this.startOffset = 0,
    this.visibleCount = 5,
    required this.dockFocusNodes,
    required this.playBtnFocusNode,
    this.onJumpLeftSidebar,
    required this.onSelectIndex,
    required this.onTapItem,
  });

  /// 保留静态签名兼容既有调用点，视觉层已去噪不再渲染多行渐变飘带。
  static (String topTitle, String? subTitle, List<Color> gradient)
      resolveCornerRibbon(Map<String, dynamic> item, int idx) {
    final rating = double.tryParse('${item['rating'] ?? 0}') ?? 0;
    if (rating >= 8.0) {
      return (
        '高分',
        rating.toStringAsFixed(1),
        const [Color(0xFF1F2937), Color(0xFF111827)],
      );
    }
    return ('', null, const [Color(0xFF1F2937), Color(0xFF111827)]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final end = (startOffset + visibleCount).clamp(0, items.length);
    final sliceStart = startOffset.clamp(0, end);
    final slice = items.sublist(sliceStart, end);
    if (slice.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final cols = visibleCount.clamp(1, 6);
        final cardW = (constraints.maxWidth - gap * (cols - 1)) / cols;
        final cardH = (cardW * 0.58).clamp(84.0, 148.0);

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(slice.length, (localIdx) {
            final idx = sliceStart + localIdx;
            final it = slice[localIdx];
            final selected = idx == safeIdx;
            final cover = HikerImageUrl.promoteToUltraHd(
              (it['banner'] ?? it['cover'] ?? it['pic'] ?? '').toString(),
            );
            final referer = '${it['referer'] ?? ''}'.trim();
            final title = (it['title'] ?? it['name'] ?? '').toString();
            final badge = (it['badge'] ?? '').toString().trim();
            final rating = double.tryParse('${it['rating'] ?? 0}') ?? 0;

            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: localIdx == cols - 1 ? 0 : gap),
                child: _DockThumbCard(
                  focusNode: idx < dockFocusNodes.length
                      ? dockFocusNodes[idx]
                      : null,
                  height: cardH,
                  cover: cover,
                  referer: referer,
                  title: title,
                  badge: badge,
                  rating: rating,
                  selected: selected,
                  accent: accent,
                  onEnter: () => onSelectIndex(idx),
                  onTap: () {
                    if (DeviceProfile.isTv(context)) {
                      onSelectIndex(idx);
                    } else {
                      onTapItem(it, idx);
                    }
                  },
                  onCustomKeyEvent: (node, event) {
                    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
                        !node.hasPrimaryFocus) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      if (idx > 0 && idx - 1 < dockFocusNodes.length) {
                        TvFocusReveal.request(dockFocusNodes[idx - 1]);
                        return KeyEventResult.handled;
                      }
                      if (idx == 0 && onJumpLeftSidebar != null) {
                        onJumpLeftSidebar!();
                        return KeyEventResult.handled;
                      }
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
                        idx + 1 < dockFocusNodes.length) {
                      TvFocusReveal.request(dockFocusNodes[idx + 1]);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      TvFocusReveal.request(playBtnFocusNode);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      return TvDirectionalTraversalPolicy.move(node, event);
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
              ),
            );
          })
            ..addAll(List.generate(
              (cols - slice.length).clamp(0, cols),
              (_) => const Expanded(child: SizedBox.shrink()),
            )),
        );
      },
    );
  }
}

class _DockThumbCard extends StatelessWidget {
  final FocusNode? focusNode;
  final double height;
  final String cover;
  final String referer;
  final String title;
  final String badge;
  final double rating;
  final bool selected;
  final Color accent;
  final VoidCallback onEnter;
  final VoidCallback onTap;
  final KeyEventResult Function(FocusNode, KeyEvent) onCustomKeyEvent;

  const _DockThumbCard({
    required this.focusNode,
    required this.height,
    required this.cover,
    required this.referer,
    required this.title,
    required this.badge,
    required this.rating,
    required this.selected,
    required this.accent,
    required this.onEnter,
    required this.onTap,
    required this.onCustomKeyEvent,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onEnter(),
      child: TvFocusable(
        focusNode: focusNode,
        scaleMultiplier: 1.03,
        borderRadius: BorderRadius.circular(10),
        showFocusBorder: false,
        onTap: onTap,
        onCustomKeyEvent: onCustomKeyEvent,
        builder: (_, isFocused) {
          final active = selected || isFocused;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                height: height,
                width: double.infinity,
                transform: Matrix4.translationValues(0, active ? -2 : 0, 0),
                decoration: BoxDecoration(
                  color: const Color(0xFF161922),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isFocused
                        ? Colors.white
                        : (selected
                            ? accent.withOpacity(0.95)
                            : Colors.white.withOpacity(0.12)),
                    width: isFocused ? 2.2 : (selected ? 1.8 : 0.7),
                  ),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.55),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ]
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: active ? 1.0 : 0.80,
                      child: HikerImage(
                        imageUrl: cover,
                        fit: BoxFit.cover,
                        fallbackReferer: referer.isNotEmpty ? referer : null,
                      ),
                    ),
                    if (rating > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.56),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withOpacity(0.16),
                              width: 0.5,
                            ),
                          ),
                          child: Text(
                            rating.toStringAsFixed(1),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    if (badge.isNotEmpty)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 18, 8, 5),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [
                                Colors.black.withOpacity(0.84),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          alignment: Alignment.bottomRight,
                          child: Text(
                            badge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.92),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? Colors.white : Colors.white.withOpacity(0.68),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 巨幕剧照坞右上角 `< 1 / N >` 翻页胶囊
class DslHeroDockPagerPill extends StatelessWidget {
  final int current;
  final int total;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const DslHeroDockPagerPill({
    super.key,
    required this.current,
    required this.total,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withOpacity(0.14), width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pagerBtn(Icons.chevron_left_rounded, onPrev),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '$current / $total',
              style: TextStyle(color: Colors.white.withOpacity(0.86), fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ),
          _pagerBtn(Icons.chevron_right_rounded, onNext),
        ],
      ),
    );
  }

  Widget _pagerBtn(IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Icon(icon, size: 16, color: Colors.white.withOpacity(0.85)),
      ),
    );
  }
}
