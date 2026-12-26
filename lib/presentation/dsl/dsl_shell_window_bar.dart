import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import '../components/tv_focusable_card.dart';

/// 独立 App-Shell 桌面顶部极简窗口控制浮条（仅 Windows 桌面呈现 - □ × 与轻量切规则开关；TV/手机严格隐藏窗口按钮）
class DslShellWindowBar extends StatelessWidget {
  final VoidCallback? onOpenRuleDrawer;
  final bool enableDragBar;
  final double top;

  const DslShellWindowBar({
    super.key,
    this.onOpenRuleDrawer,
    this.enableDragBar = true,
    this.top = 0,
  });

  @override
  Widget build(BuildContext context) {
    final isDesktop = DeviceProfile.isDesktop(context);
    final isTv = DeviceProfile.isTv(context);
    final isWin = isDesktop && WindowService.isWindows;
    if (!isWin && onOpenRuleDrawer == null) return const SizedBox.shrink();
    if (isTv && onOpenRuleDrawer == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final showDrag = isWin && enableDragBar;
    return Positioned(
      top: top,
      left: showDrag ? 0 : null,
      right: 0,
      height: 36,
      child: Row(
        mainAxisSize: showDrag ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (showDrag)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => WindowService.startDragging(),
                onDoubleTap: WindowService.maximize,
                child: const SizedBox.expand(),
              ),
            )
          else if (enableDragBar)
            const Spacer(),
          if (onOpenRuleDrawer != null)
            Tooltip(
              message: '切换墨海其他小程序',
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TvFocusable(
                  scaleMultiplier: 1.05,
                  borderRadius: BorderRadius.circular(999),
                  showFocusBorder: isTv,
                  showFocusShadow: isTv,
                  onTap: onOpenRuleDrawer,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.cardColor.withOpacity(0.72),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: theme.dividerColor, width: 0.8),
                    ),
                    child: Icon(Icons.apps_rounded, size: 15, color: theme.colorScheme.onSurface.withOpacity(0.72)),
                  ),
                ),
              ),
            ),
          if (isWin) ...[
            const _ShellCaptionBtn(icon: Icons.remove_rounded, tooltip: '最小化', onTap: WindowService.minimize),
            const _ShellCaptionBtn(icon: Icons.crop_square_rounded, tooltip: '最大化', onTap: WindowService.maximize),
            const _ShellCaptionBtn(icon: Icons.close_rounded, tooltip: '关闭', isClose: true, onTap: WindowService.close),
          ],
        ],
      ),
    );
  }
}

class _ShellCaptionBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;

  const _ShellCaptionBtn({required this.icon, required this.tooltip, required this.onTap, this.isClose = false});

  @override
  State<_ShellCaptionBtn> createState() => _ShellCaptionBtnState();
}

class _ShellCaptionBtnState extends State<_ShellCaptionBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = _hovered ? (widget.isClose ? const Color(0xFFE81123) : theme.dividerColor) : Colors.transparent;
    final fg = _hovered && widget.isClose ? Colors.white : theme.colorScheme.onSurface.withOpacity(0.78);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(width: 38, height: 34, color: bg, alignment: Alignment.center, child: Icon(widget.icon, size: 15, color: fg)),
      ),
    );
  }
}
