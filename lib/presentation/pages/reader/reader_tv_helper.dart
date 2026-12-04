import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/reader_theme.dart';
import '../../components/tv_focusable_card.dart';

/// 阅读器家族 (小说 / TXT / 漫画) 共享 TV D-Pad 遥控器按键调度与无障碍焦点控件库
class ReaderTvHelper {
  ReaderTvHelper._();

  static KeyEventResult handleKeyEvent({
    required KeyEvent event,
    required bool showControls,
    required double viewportHeight,
    ScrollController? scrollController,
    required VoidCallback onToggleControls,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
    VoidCallback? onPreviousPage,
    VoidCallback? onNextPage,
    VoidCallback? onOpenDrawer,
    bool Function()? onEnsureControlsFocus,
    VoidCallback? onExit,
  }) {
    final isRepeat = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && !isRepeat) return KeyEventResult.ignored;

    final key = event.logicalKey;

    if (showControls) {
      if (!isRepeat &&
          (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack)) {
        onToggleControls();
        return KeyEventResult.handled;
      }
      if (!isRepeat && key == LogicalKeyboardKey.contextMenu && onOpenDrawer != null) {
        onOpenDrawer();
        return KeyEventResult.handled;
      }
      if (!isRepeat &&
          onEnsureControlsFocus != null &&
          (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter) &&
          onEnsureControlsFocus()) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.pageDown) {
      if (scrollController != null && scrollController.hasClients) {
        final step = math.max(180.0, viewportHeight * 0.72);
        final maxExtent = scrollController.position.maxScrollExtent;
        final target = (scrollController.offset + step).clamp(0.0, maxExtent);
        scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      } else if (onNextPage != null) {
        onNextPage();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.pageUp) {
      if (scrollController != null && scrollController.hasClients) {
        final step = math.max(180.0, viewportHeight * 0.72);
        final target = (scrollController.offset - step).clamp(0.0, scrollController.position.maxScrollExtent);
        scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      } else if (onPreviousPage != null) {
        onPreviousPage();
      }
      return KeyEventResult.handled;
    }

    if (isRepeat) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      onToggleControls();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.contextMenu && onOpenDrawer != null) {
      onOpenDrawer();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaTrackPrevious ||
        key == LogicalKeyboardKey.mediaRewind) {
      if (onPreviousPage != null) {
        onPreviousPage();
      } else {
        onPrevious();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaTrackNext ||
        key == LogicalKeyboardKey.mediaFastForward) {
      if (onNextPage != null) {
        onNextPage();
      } else {
        onNext();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      onExit?.call();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }
}

/// 避免嵌套 Focus 陷阱的阅读器顶部/面板 TV 图标按钮
class ReaderTvIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final String? tooltip;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool autoFocus;

  const ReaderTvIconButton({
    super.key,
    required this.icon,
    required this.color,
    this.size = 21,
    this.tooltip,
    this.onTap,
    this.focusNode,
    this.autoFocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final button = TvFocusable(
      focusNode: focusNode,
      autoFocus: autoFocus,
      canRequestFocus: enabled,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.1,
      focusBorderColor: Colors.amberAccent,
      onTap: onTap,
      builder: (_, isFocused) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isFocused ? color.withAlpha(64) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(icon, size: size, color: enabled ? color : color.withAlpha(80)),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: button) : button;
  }
}

/// 阅读器通用上一章/下一章焦点动作胶囊按钮
class ReaderTvPillButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool iconTrailing;
  final Color foregroundColor;
  final Color? backgroundColor;
  final BorderSide? borderSide;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool autoFocus;

  const ReaderTvPillButton({
    super.key,
    required this.label,
    required this.icon,
    this.iconTrailing = false,
    required this.foregroundColor,
    this.backgroundColor,
    this.borderSide,
    this.onTap,
    this.focusNode,
    this.autoFocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final effectiveFg = enabled ? foregroundColor : foregroundColor.withAlpha(90);
    return TvFocusable(
      focusNode: focusNode,
      autoFocus: autoFocus,
      canRequestFocus: enabled,
      borderRadius: BorderRadius.circular(18),
      scaleMultiplier: 1.05,
      focusBorderColor: Colors.amberAccent,
      onTap: onTap,
      builder: (ctx, isFocused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isFocused
              ? (backgroundColor ?? Theme.of(ctx).colorScheme.primary.withAlpha(80))
              : backgroundColor,
          borderRadius: BorderRadius.circular(18),
          border: borderSide != null ? Border.fromBorderSide(borderSide!) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!iconTrailing) ...[
              Icon(icon, size: 14, color: effectiveFg),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: effectiveFg),
            ),
            if (iconTrailing) ...[
              const SizedBox(width: 6),
              Icon(icon, size: 14, color: effectiveFg),
            ],
          ],
        ),
      ),
    );
  }
}

/// 阅读器护眼主题配色选择器（TV D-Pad 可逐个聚焦切换）
class ReaderTvThemeSwatches extends StatelessWidget {
  final ReaderThemeMode currentMode;
  final Color inkColor;
  final ValueChanged<ReaderThemeMode> onChanged;

  const ReaderTvThemeSwatches({
    super.key,
    required this.currentMode,
    required this.inkColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: ReaderThemeMode.values.map((mode) {
        final cfg = ReaderThemeConfig.fromMode(mode);
        final isSelected = currentMode == mode;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: TvFocusable(
            borderRadius: BorderRadius.circular(16),
            scaleMultiplier: 1.15,
            onTap: () => onChanged(mode),
            builder: (_, isFocused) => Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: cfg.background,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected
                      ? Colors.blueAccent
                      : (isFocused ? Colors.amberAccent : inkColor.withAlpha(80)),
                  width: isSelected || isFocused ? 2.5 : 1,
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// 阅读器章节目录通用焦点列表项
class ReaderTvChapterListTile extends StatelessWidget {
  final String title;
  final bool isSelected;
  final ReaderThemeConfig theme;
  final bool autoFocus;
  final VoidCallback onTap;

  const ReaderTvChapterListTile({
    super.key,
    required this.title,
    required this.isSelected,
    required this.theme,
    this.autoFocus = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: TvFocusable(
        autoFocus: autoFocus,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: isTv ? 1.02 : 1.01,
        onTap: onTap,
        builder: (_, isFocused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isFocused
                ? Theme.of(context).colorScheme.primaryContainer.withAlpha(135)
                : (isSelected ? theme.barColor : Colors.transparent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: isSelected || isFocused ? FontWeight.bold : FontWeight.normal,
              color: isSelected || isFocused ? theme.textColor : theme.textColor.withAlpha(195),
            ),
          ),
        ),
      ),
    );
  }
}
