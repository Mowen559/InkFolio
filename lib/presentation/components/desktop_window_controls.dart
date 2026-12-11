import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/compact_window_controller.dart';
import '../../core/window/window_service.dart';

/// 桌面端通用窗口控制按钮组（最小化 / 最大化还原 / 关闭 + Electron 同款关闭确认弹窗）
class DesktopWindowControls extends StatefulWidget {
  final bool lightForeground;
  final bool compact;

  const DesktopWindowControls({
    super.key,
    this.lightForeground = false,
    this.compact = false,
  });

  static const String _closeActionPrefKey = 'desktop_close_action';

  /// 统一处理桌面端关闭按钮点击（支持记住用户选择）
  static Future<void> handleClose(BuildContext context) async {
    if (!WindowService.isDesktop) return;
    try {
      final saved = await AppDatabase.instance.getVar(_closeActionPrefKey);
      if (saved == 'minimize') {
        await WindowService.minimize();
        return;
      }
      if (saved == 'close') {
        await WindowService.close();
        return;
      }
    } catch (_) {}

    if (!context.mounted) return;
    final result = await showDialog<({String action, bool dontAskAgain})>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => const _DesktopCloseConfirmDialog(),
    );
    if (result == null) return;

    if (result.dontAskAgain) {
      try {
        await AppDatabase.instance.putVar(_closeActionPrefKey, result.action);
      } catch (_) {}
    }
    if (result.action == 'minimize') {
      await WindowService.minimize();
    } else {
      await WindowService.close();
    }
  }

  @override
  State<DesktopWindowControls> createState() => _DesktopWindowControlsState();
}

class _DesktopWindowControlsState extends State<DesktopWindowControls> {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    CompactWindowController.instance.addListener(_onWindowStateChanged);
    DeviceProfile.overrideModeNotifier.addListener(_onWindowStateChanged);
    _syncMaximized();
  }

  @override
  void dispose() {
    CompactWindowController.instance.removeListener(_onWindowStateChanged);
    DeviceProfile.overrideModeNotifier.removeListener(_onWindowStateChanged);
    super.dispose();
  }

  void _onWindowStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _syncMaximized() async {
    if (!WindowService.isDesktop) return;
    final max = await WindowService.isMaximized();
    if (mounted) setState(() => _isMaximized = max);
  }

  @override
  Widget build(BuildContext context) {
    if (!WindowService.isDesktop || !DeviceProfile.isDesktop(context)) {
      return const SizedBox.shrink();
    }
    final compactCtrl = CompactWindowController.instance;
    final isCompactWin = compactCtrl.isCompact || compactCtrl.isSlackerMini;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CaptionBtn(
          icon: isCompactWin ? Icons.open_in_full_rounded : Icons.picture_in_picture_alt_rounded,
          iconSize: 13,
          tooltip: isCompactWin ? '还原常规窗口' : '置顶小窗',
          lightForeground: widget.lightForeground,
          compact: widget.compact,
          onTap: () => compactCtrl.toggleSmartCompactMode(),
        ),
        _CaptionBtn(
          icon: Icons.remove_rounded,
          tooltip: '最小化',
          lightForeground: widget.lightForeground,
          compact: widget.compact,
          onTap: WindowService.minimize,
        ),
        _CaptionBtn(
          icon: _isMaximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
          iconSize: _isMaximized ? 12 : 14,
          tooltip: _isMaximized ? '还原' : '最大化',
          lightForeground: widget.lightForeground,
          compact: widget.compact,
          onTap: () async {
            final max = await WindowService.maximize();
            if (mounted) setState(() => _isMaximized = max);
          },
        ),
        _CaptionBtn(
          icon: Icons.close_rounded,
          tooltip: '关闭',
          isClose: true,
          lightForeground: widget.lightForeground,
          compact: widget.compact,
          onTap: () => DesktopWindowControls.handleClose(context),
        ),
      ],
    );
  }
}

class _CaptionBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;
  final bool lightForeground;
  final bool compact;
  final double iconSize;

  const _CaptionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
    this.lightForeground = false,
    this.compact = false,
    this.iconSize = 15,
  });

  @override
  State<_CaptionBtn> createState() => _CaptionBtnState();
}

class _CaptionBtnState extends State<_CaptionBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseFg = widget.lightForeground
        ? Colors.white.withOpacity(0.9)
        : (isDark ? Colors.white.withOpacity(0.85) : Colors.black87);
    final bgColor = _hovered
        ? (widget.isClose
            ? const Color(0xFFE81123)
            : (widget.lightForeground || isDark
                ? Colors.white.withOpacity(0.14)
                : Colors.black.withOpacity(0.08)))
        : Colors.transparent;
    final fgColor = (_hovered && widget.isClose) ? Colors.white : baseFg;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: widget.compact ? 36 : 42,
            height: widget.compact ? 30 : 34,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: fgColor),
          ),
        ),
      ),
    );
  }
}

class _DesktopCloseConfirmDialog extends StatefulWidget {
  const _DesktopCloseConfirmDialog();

  @override
  State<_DesktopCloseConfirmDialog> createState() => _DesktopCloseConfirmDialogState();
}

class _DesktopCloseConfirmDialogState extends State<_DesktopCloseConfirmDialog> {
  String _selectedAction = 'close';
  bool _dontAskAgain = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('点击关闭按钮以后：', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RadioListTile<String>(
            value: 'minimize',
            groupValue: _selectedAction,
            onChanged: (v) => setState(() => _selectedAction = v ?? 'minimize'),
            title: const Text('最小化窗口', style: TextStyle(fontSize: 14)),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
          RadioListTile<String>(
            value: 'close',
            groupValue: _selectedAction,
            onChanged: (v) => setState(() => _selectedAction = v ?? 'close'),
            title: const Text('退出应用', style: TextStyle(fontSize: 14)),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
          const SizedBox(height: 4),
          CheckboxListTile(
            value: _dontAskAgain,
            onChanged: (v) => setState(() => _dontAskAgain = v ?? false),
            title: const Text('不再提醒', style: TextStyle(fontSize: 13)),
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((action: _selectedAction, dontAskAgain: _dontAskAgain)),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
