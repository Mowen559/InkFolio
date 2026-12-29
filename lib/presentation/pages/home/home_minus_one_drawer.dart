import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_accordion_sidebar.dart';
import '../../components/tv_focus_navigation.dart';
import '../../components/tv_focus_reveal.dart';

/// 负一屏规则侧边抽屉组件 (HomeMinusOneDrawer)
///
/// 专职负责：
/// 1. 左侧抽屉手势滑动展开与收起；
/// 2. 背景毛玻璃与半透明遮罩淡入淡出；
/// 3. 承载 HikerAccordionSidebar 规则折叠面板与管理入口。
class HomeMinusOneDrawer extends StatefulWidget {
  static double panelWidthFor(double screenWidth) => screenWidth < DeepBreakpoints.mediumMax
      ? (screenWidth * 0.88).clamp(math.min(290.0, screenWidth * 0.92), 460.0)
      : (screenWidth / 3).clamp(380.0, 640.0);

  static double widePanelWidthFor(double screenWidth) => screenWidth < DeepBreakpoints.mediumMax
      ? panelWidthFor(screenWidth)
      : (screenWidth * 0.48).clamp(math.min(520.0, screenWidth * 0.72), 680.0);

  /// 统一处理首页与负一屏抽屉的返回键层级收起、路由出栈及双击退出提示。
  static DateTime? handleBackNavigation(
    BuildContext context, {
    required bool didPop,
    required bool isMinusOneOpen,
    required VoidCallback closeMinusOne,
    required int currentNavIndex,
    required VoidCallback resetToHome,
    required bool canPopStack,
    required bool Function() tryInlinePlayerBack,
    required VoidCallback popFrame,
    bool Function()? tryReturnToHomeSurface,
    required DateTime? lastPopTime,
  }) {
    if (didPop) return lastPopTime;
    if (isMinusOneOpen) {
      closeMinusOne();
      return lastPopTime;
    }
    if (currentNavIndex != 0) {
      resetToHome();
      return lastPopTime;
    }
    if (canPopStack) {
      if (tryInlinePlayerBack()) return lastPopTime;
      popFrame();
      return lastPopTime;
    }
    if (tryReturnToHomeSurface != null && tryReturnToHomeSurface()) {
      return lastPopTime;
    }
    final now = DateTime.now();
    if (lastPopTime == null ||
        now.difference(lastPopTime) > const Duration(seconds: 2)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('再按一次返回键退出墨海云笈'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return now;
    }
    SystemNavigator.pop();
    return lastPopTime;
  }

  final Animation<double> animation;
  final AnimationController? controller;
  final double panelWidth;
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onRefreshRules;
  final VoidCallback onOpenImport;
  final VoidCallback? onOpenCloudPassport;
  final VoidCallback? onOpenSourceManagement;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenHistory;
  final VoidCallback? onOpenDownloads;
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
    this.onOpenCloudPassport,
    this.onOpenSourceManagement,
    this.onOpenSettings,
    this.onOpenHistory,
    this.onOpenDownloads,
    required this.onClose,
  });

  @override
  State<HomeMinusOneDrawer> createState() => _HomeMinusOneDrawerState();
}

class _HomeMinusOneDrawerState extends State<HomeMinusOneDrawer> {
  final _scope = FocusScopeNode(debugLabel: 'minus-one-modal');
  FocusNode? _opener;
  bool _wasOpen = false, _restore = true, _widePanel = false;

  @override
  void initState() {
    super.initState();
    widget.animation.addListener(_visibilityChanged);
  }

  @override
  void didUpdateWidget(covariant HomeMinusOneDrawer old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      old.animation.removeListener(_visibilityChanged);
      widget.animation.addListener(_visibilityChanged);
    }
  }

  void _visibilityChanged() {
    final open = widget.animation.value > 0 ||
        widget.controller?.status == AnimationStatus.forward;
    if (open && !_wasOpen) {
      _opener = FocusManager.instance.primaryFocus;
      _restore = true;
    }
    if (!open && _wasOpen && _restore) {
      final target = _opener;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _wasOpen ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        if (target != null) {
          TvFocusReveal.request(target, intent: TvFocusIntent.restore);
        }
      });
    }
    _wasOpen = open;
  }

  void _selectRule(HikerRule rule) {
    _restore = rule.id == widget.currentRule?.id;
    widget.onSelectRule(rule);
  }

  @override
  void dispose() {
    widget.animation.removeListener(_visibilityChanged);
    _opener = null;
    _scope.dispose();
    super.dispose();
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (widget.controller != null) {
      widget.controller!.value = (widget.controller!.value +
              details.delta.dx / widget.panelWidth)
          .clamp(0.0, 1.0);
    }
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (widget.controller != null) {
      final vx = details.velocity.pixelsPerSecond.dx;
      if (vx < -320 ||
          (vx.abs() <= 320 && widget.controller!.value < 0.65)) {
        widget.onClose();
      } else {
        widget.controller!.animateTo(1.0, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    final activeWidth = _widePanel ? HomeMinusOneDrawer.widePanelWidthFor(screenW) : widget.panelWidth;
    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, child) {
        final progress = widget.animation.value;
        if (progress <= 0.001) {
          return const SizedBox.shrink();
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              key: const ValueKey('home_minus_one_drawer_mask'),
              onTap: widget.onClose,
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: _handleHorizontalDragUpdate,
              onHorizontalDragEnd: _handleHorizontalDragEnd,
              child: Container(
                color: Colors.black.withOpacity(0.28 * progress),
              ),
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              top: 0,
              bottom: 0,
              left: 0,
              width: activeWidth,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragUpdate: _handleHorizontalDragUpdate,
                onHorizontalDragEnd: _handleHorizontalDragEnd,
                child: FractionalTranslation(
                  translation: Offset(progress - 1.0, 0.0),
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
      child: TvNavigationScope(
          scopeNode: _scope,
          onBack: widget.onClose,
          child: Material(
            elevation: 14,
            shadowColor: Colors.black38,
            color: Colors.transparent,
            borderRadius: activeWidth >= screenW - 1
                ? BorderRadius.zero
                : const BorderRadius.horizontal(right: Radius.circular(18)),
            clipBehavior: Clip.antiAlias,
            child: ScaffoldMessenger(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                resizeToAvoidBottomInset: false,
                body: SafeArea(
                  right: false,
                  child: HikerAccordionSidebar(
                    rules: widget.rules,
                    currentRule: widget.currentRule,
                    basePanelWidth: widget.panelWidth,
                    widePanelWidth: HomeMinusOneDrawer.widePanelWidthFor(screenW),
                    onSelectRule: _selectRule,
                    onRefreshRules: widget.onRefreshRules,
                    onOpenImport: widget.onOpenImport,
                    onRichPanelExpandedChanged: (wide) {
                      if (mounted && _widePanel != wide) setState(() => _widePanel = wide);
                    },
                    onOpenCloudPassport: () {
                      widget.onClose();
                      widget.onOpenCloudPassport?.call();
                    },
                    onOpenSourceManagement: widget.onOpenSourceManagement,
                    onOpenSettings: widget.onOpenSettings,
                    onOpenHistory: widget.onOpenHistory,
                    onOpenDownloads: widget.onOpenDownloads,
                    onClose: widget.onClose,
                    autofocus: true,
                  ),
                ),
              ),
            ),
          )),
    );
  }
}
