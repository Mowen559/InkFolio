import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_accordion_sidebar.dart';

/// 负一屏规则侧边抽屉组件 (HomeMinusOneDrawer)
///
/// 专职负责：
/// 1. 左侧抽屉手势滑动展开与收起；
/// 2. 背景毛玻璃与半透明遮罩淡入淡出；
/// 3. 承载 HikerAccordionSidebar 规则折叠面板与管理入口。
class HomeMinusOneDrawer extends StatelessWidget {
  final Animation<double> animation;
  final AnimationController? controller;
  final double panelWidth;
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onRefreshRules;
  final VoidCallback onOpenImport;
  final VoidCallback onOpenDownloads;
  final VoidCallback onClose;

  const HomeMinusOneDrawer({
    super.key,
    required this.animation,
    this.controller,
    required this.panelWidth,
    required this.rules,
    required this.currentRule,
    required this.onSelectRule,
    required this.onRefreshRules,
    required this.onOpenImport,
    required this.onOpenDownloads,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final progress = animation.value;
        if (progress <= 0.001) {
          return const SizedBox.shrink();
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              key: const ValueKey('home_minus_one_drawer_mask'),
              onTap: onClose,
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (details) {
                if (controller != null) {
                  controller!.value =
                      (controller!.value + details.delta.dx / panelWidth).clamp(0.0, 1.0);
                }
              },
              onHorizontalDragEnd: (details) {
                if (controller != null) {
                  final vx = details.velocity.pixelsPerSecond.dx;
                  if (vx < -320 || (vx.abs() <= 320 && controller!.value < 0.65)) {
                    onClose();
                  } else {
                    controller!.animateTo(1.0, curve: Curves.easeOutCubic);
                  }
                }
              },
              child: Container(
                color: Colors.black.withOpacity(0.28 * progress),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: panelWidth,
              child: FractionalTranslation(
                translation: Offset(progress - 1.0, 0.0),
                child: child,
              ),
            ),
          ],
        );
      },
      child: Material(
        elevation: 14,
        shadowColor: Colors.black38,
        color: theme.scaffoldBackgroundColor,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          child: HikerAccordionSidebar(
            rules: rules,
            currentRule: currentRule,
            onSelectRule: onSelectRule,
            onRefreshRules: onRefreshRules,
            onOpenImport: onOpenImport,
            onOpenDownloads: onOpenDownloads,
          ),
        ),
      ),
    );
  }
}
