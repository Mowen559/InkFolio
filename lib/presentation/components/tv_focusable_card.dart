import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/device/tv_remote_key_mapper.dart';

/// TV 端遥控器空间寻焦与卡片交互包装器 (TvFocusable)
///
/// 具备三大特性：
/// 1. 遥控器 D-Pad 上下左右移动时平滑聚焦、聚焦微缩放 (1.06x) 与外发光边框轮廓；
/// 2. 捕获遥控器 OK / Select / Enter 键触发点击，捕获 Menu 键触发长按/副菜单；
/// 3. 在触控设备（手机/平板）上降级为原生水波纹反馈，零负担无缝跨端。
class TvFocusable extends StatefulWidget {
  final Widget? child;
  final Widget Function(BuildContext context, bool isFocused)? builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final FocusNode? focusNode;
  final bool autoFocus;
  final BorderRadius? borderRadius;
  final double scaleMultiplier;
  final Color? focusBorderColor;
  final bool showFocusBorder;
  final bool showFocusShadow;
  final bool canRequestFocus;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onCustomKeyEvent;

  const TvFocusable({
    super.key,
    this.child,
    this.builder,
    this.onTap,
    this.onLongPress,
    this.focusNode,
    this.autoFocus = false,
    this.borderRadius,
    this.scaleMultiplier = 1.06,
    this.focusBorderColor,
    this.showFocusBorder = true,
    this.showFocusShadow = true,
    this.canRequestFocus = true,
    this.onCustomKeyEvent,
  }) : assert(child != null || builder != null, 'Either child or builder must be provided');

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> with SingleTickerProviderStateMixin {
  static int _lastDirectionalKeyMs = 0;
  static bool _keyMonitorInstalled = false;

  static void _ensureDirectionalKeyMonitor() {
    if (_keyMonitorInstalled) return;
    _keyMonitorInstalled = true;
    HardwareKeyboard.instance.addHandler((event) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight ||
            k == LogicalKeyboardKey.tab) {
          _lastDirectionalKeyMs = DateTime.now().millisecondsSinceEpoch;
        }
      }
      return false;
    });
  }

  late FocusNode _effectiveFocusNode;
  bool _isFocused = false;
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _ensureDirectionalKeyMonitor();
    _effectiveFocusNode = widget.focusNode ?? FocusNode();
    _effectiveFocusNode.addListener(_handleFocusChange);

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );

    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: widget.scaleMultiplier,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant TvFocusable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _effectiveFocusNode.removeListener(_handleFocusChange);
      if (oldWidget.focusNode == null) {
        _effectiveFocusNode.dispose();
      }
      _effectiveFocusNode = widget.focusNode ?? FocusNode();
      _effectiveFocusNode.addListener(_handleFocusChange);
      _isFocused = _effectiveFocusNode.hasPrimaryFocus;
      if (_isFocused) {
        _animationController.forward();
      } else {
        _animationController.reverse();
      }
    }
  }

  void _handleFocusChange() {
    if (!mounted || !context.mounted) return;
    final focused = _effectiveFocusNode.hasPrimaryFocus;
    setState(() => _isFocused = focused);

    if (focused) {
      _animationController.forward();
      // 仅在 TV 设备或真实方向键/Tab 寻焦触发时平滑跟焦，杜绝鼠标点击/触控/浮层恢复焦点导致页面整体上拉跳动
      final isTvDevice = DeviceProfile.isTv(context);
      final isRecentKeyNav = (DateTime.now().millisecondsSinceEpoch - _lastDirectionalKeyMs) <= 380;
      final shouldEnsureVisible =
          (isTvDevice && FocusManager.instance.highlightMode == FocusHighlightMode.traditional) || isRecentKeyNav;
      if (shouldEnsureVisible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              context.mounted &&
              _effectiveFocusNode.hasPrimaryFocus &&
              Scrollable.maybeOf(context) != null) {
            Scrollable.ensureVisible(
              context,
              alignment: isTvDevice ? 0.5 : 0.35,
              alignmentPolicy:
                  isTvDevice ? ScrollPositionAlignmentPolicy.explicit : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            );
          }
        });
      }
    } else {
      _animationController.reverse();
    }
  }

  @override
  void dispose() {
    _effectiveFocusNode.removeListener(_handleFocusChange);
    if (widget.focusNode == null) {
      _effectiveFocusNode.dispose();
    }
    _animationController.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    // 0. 优先允许外部拦截器处理特定键盘事件 (例如多维分级菜单的上下行跳转联动)
    if (widget.onCustomKeyEvent != null) {
      final customResult = widget.onCustomKeyEvent!(node, event);
      if (customResult != KeyEventResult.ignored) {
        return customResult;
      }
    }

    if (event is KeyRepeatEvent &&
        ((TvRemoteKeyMapper.isSelectKey(event.logicalKey) && widget.onTap != null) ||
            (TvRemoteKeyMapper.isMenuKey(event.logicalKey) && widget.onLongPress != null))) {
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    // 1. 遥控器确定键 (Center / Select / Enter / Space)
    if (TvRemoteKeyMapper.isSelectKey(event.logicalKey)) {
      if (widget.onTap != null) {
        widget.onTap!();
        return KeyEventResult.handled;
      }
    }

    // 2. 遥控器菜单键 (Menu / ContextMenu)
    if (TvRemoteKeyMapper.isMenuKey(event.logicalKey)) {
      if (widget.onLongPress != null) {
        widget.onLongPress!();
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final radius = widget.borderRadius ?? BorderRadius.circular(12);
    final borderColor = widget.focusBorderColor ?? theme.colorScheme.primary;

    return Focus(
      focusNode: _effectiveFocusNode,
      autofocus: widget.autoFocus && widget.canRequestFocus,
      canRequestFocus: widget.canRequestFocus,
      skipTraversal: !widget.canRequestFocus,
      onKeyEvent: _handleKeyEvent,
      child: AnimatedBuilder(
        animation: _scaleAnimation,
        builder: (context, child) {
          return Transform.scale(
            scale: _scaleAnimation.value,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: (_isFocused && widget.showFocusShadow)
                    ? [
                        BoxShadow(
                          color: borderColor.withOpacity(0.45),
                          blurRadius: isTv ? 16 : 8,
                          spreadRadius: isTv ? 3 : 1,
                        ),
                      ]
                    : null,
              ),
              child: child,
            ),
          );
        },
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            canRequestFocus: false,
            borderRadius: radius,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                widget.builder != null ? widget.builder!(context, _isFocused) : widget.child!,
                // 聚焦时的高亮呼吸边框轮廓 (仅当启用聚焦边框时展示)
                if (_isFocused && widget.showFocusBorder)
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                          color: borderColor,
                          width: isTv ? 2.5 : 1.8,
                        ),
                      ),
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

/// 兼容别名
typedef TvFocusableCard = TvFocusable;
