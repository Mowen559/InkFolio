import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import '../components/tv_focus_navigation.dart';
import '../components/tv_focus_reveal.dart';
import '../../core/device/device_profile.dart';

/// 优酷旗舰级全宽横跨巨幕底部的交互式焦点海报坞（每张卡片均支持 TV 遥控器获焦联动巨幕背景 + 回车直达）
class DslHeroShowcaseDock extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final int safeIdx;
  final List<FocusNode> dockFocusNodes;
  final FocusNode playBtnFocusNode;
  final VoidCallback? onJumpLeftSidebar;
  final ValueChanged<int> onSelectIndex;
  final void Function(Map<String, dynamic> item, int index) onTapItem;

  const DslHeroShowcaseDock({
    super.key,
    required this.items,
    required this.safeIdx,
    required this.dockFocusNodes,
    required this.playBtnFocusNode,
    this.onJumpLeftSidebar,
    required this.onSelectIndex,
    required this.onTapItem,
  });

  static (String topTitle, String? subTitle, List<Color> gradient) resolveCornerRibbon(
    Map<String, dynamic> item,
    int idx,
  ) {
    final rating = double.tryParse('${item['rating'] ?? 0}') ?? 0;
    if (rating >= 8.0) {
      return ('高分榜', '${rating.toStringAsFixed(1)}分', const [Color(0xFF2563EB), Color(0xFF1D4ED8)]);
    }
    if (idx < 2) {
      return ('新上线', 'NEW', const [Color(0xFF2563EB), Color(0xFF3B82F6)]);
    }
    if (idx < 5) {
      return ('热度榜', 'TOP', const [Color(0xFF1E40AF), Color(0xFF2563EB)]);
    }
    return ('加追榜', 'TOP', const [Color(0xFF3730A3), Color(0xFF4F46E5)]);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth;
        const gap = 12.0;
        final count = items.length;
        final rawCardW = count > 0 ? (availW - gap * (count - 1)) / count : 118.0;
        final cardW = rawCardW.clamp(104.0, 146.0);
        final cardH = cardW * 1.34;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          clipBehavior: Clip.none,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: List.generate(count, (idx) {
              final it = items[idx];
              final selected = idx == safeIdx;
              final cover = HikerImageUrl.promoteToUltraHd((it['cover'] ?? it['pic'] ?? '').toString());
              final referer = '${it['referer'] ?? ''}'.trim();
              final title = (it['title'] ?? it['name'] ?? '').toString();
              final badge = (it['badge'] ?? '').toString();
              final subtitle = (it['subtitle'] ?? '').toString();
              final (rTop, rSub, rColors) = resolveCornerRibbon(it, idx);

              return Padding(
                padding: EdgeInsets.only(right: idx == count - 1 ? 0 : gap),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => onSelectIndex(idx),
                  child: TvFocusable(
                    focusNode: idx < dockFocusNodes.length ? dockFocusNodes[idx] : null,
                    scaleMultiplier: 1.05,
                    borderRadius: BorderRadius.circular(10),
                    showFocusBorder: false,
                    onTap: () { if (DeviceProfile.isTv(context)) { onSelectIndex(idx); } else { onTapItem(it,idx); } },
                    onCustomKeyEvent: (node, event) {
                      if ((event is! KeyDownEvent && event is! KeyRepeatEvent) || !node.hasPrimaryFocus) return KeyEventResult.ignored;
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
                      if (event.logicalKey == LogicalKeyboardKey.arrowRight && idx + 1 < dockFocusNodes.length) {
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
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft || event.logicalKey == LogicalKeyboardKey.arrowRight) return KeyEventResult.handled;
                      return KeyEventResult.ignored;
                    },
                    builder: (_, isFocused) {

                      final active = selected || isFocused;
                      return SizedBox(
                        width: cardW,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: cardW,
                              height: cardH,
                              transform: Matrix4.translationValues(0, active ? -4 : 0, 0),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isFocused
                                      ? Colors.white
                                      : (selected ? Colors.white.withOpacity(0.75) : Colors.white.withOpacity(0.10)),
                                  width: isFocused ? 2.4 : (selected ? 1.6 : 0.8),
                                ),
                                boxShadow: active
                                    ? [BoxShadow(color: Colors.black.withOpacity(0.55), blurRadius: 16, offset: const Offset(0, 6))]
                                    : null,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null),
                                  // 左上角优酷式榜单角标
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(colors: rColors, begin: Alignment.topLeft, end: Alignment.bottomRight),
                                        borderRadius: const BorderRadius.only(bottomRight: Radius.circular(8)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(rTop, style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700, height: 1.1)),
                                          if (rSub != null)
                                            Text(rSub, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w900, height: 1.1)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // 右上角微标
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.52),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text('精选', style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                  // 底部暗幕与集数状态
                                  if (badge.isNotEmpty)
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      child: Container(
                                        padding: const EdgeInsets.fromLTRB(7, 20, 7, 6),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.bottomCenter,
                                            end: Alignment.topCenter,
                                            colors: [Colors.black.withOpacity(0.88), Colors.black.withOpacity(0.35), Colors.transparent],
                                          ),
                                        ),
                                        child: Text(
                                          badge,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: Color(0xFFE5E7EB), fontSize: 10.5, fontWeight: FontWeight.w600),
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
                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? Colors.white : const Color(0xFF9CA3AF),
                              ),
                            ),
                            if (subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}
