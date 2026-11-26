import 'package:flutter/material.dart';
import '../tv_focusable_card.dart';

/// 现代流媒体极简 `<` 返回按钮 (ImmersiveBackButton)
///
/// 对标现代视频播放器左上角返回样式：
/// - 使用 crisp `<` 折线图标 (`arrow_back_ios_new_rounded`)；
/// - `overMedia: true` 时自动切换高对比亮白态并附带柔和暗影（适配明暗画面）；
/// - 完整支持语义标签与 TV 遥控器 `TvFocusable` 焦点框。
class ImmersiveBackButton extends StatelessWidget {
  final VoidCallback? onTap;
  final bool overMedia;
  final Color? iconColor;
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode, KeyEvent)? onCustomKeyEvent;
  final double iconSize;
  final double hitSize;
  final String tooltip;

  const ImmersiveBackButton({
    super.key,
    required this.onTap,
    this.overMedia = false,
    this.iconColor,
    this.focusNode,
    this.onCustomKeyEvent,
    this.iconSize = 20.0,
    this.hitSize = 38.0,
    this.tooltip = '返回上一级',
  });

  /// 为全屏/无顶栏内容叠加安全区保护的左上角极简 `<` 返回按钮
  static Widget wrapWithFloatingBack({
    required Widget child,
    required VoidCallback? onTap,
    bool enabled = true,
    bool protectBodySafeArea = false,
  }) {
    if (!enabled) return child;
    return Stack(
      children: [
        protectBodySafeArea ? SafeArea(child: child) : child,
        Positioned(
          top: 0,
          left: 0,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: ImmersiveBackButton(overMedia: true, onTap: onTap),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        iconColor ?? (overMedia ? Colors.white : Theme.of(context).colorScheme.onSurface);

    return Semantics(
      label: tooltip,
      button: true,
      child: Tooltip(
        message: tooltip,
        child: TvFocusable(
          focusNode: focusNode,
          onCustomKeyEvent: onCustomKeyEvent,
          onTap: onTap,
          borderRadius: BorderRadius.circular(hitSize / 2),
          scaleMultiplier: 1.08,
          child: Container(
            width: hitSize,
            height: hitSize,
            alignment: Alignment.center,
            decoration: overMedia
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withOpacity(0.24),
                  )
                : null,
            child: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: iconSize,
              color: effectiveColor,
              shadows: overMedia
                  ? const [
                      Shadow(
                        color: Colors.black87,
                        blurRadius: 8,
                        offset: Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// 沉浸式详情/子页面极简顶部返回导航栏 (安全区避让 + `<` 折线返回)
class ImmersiveBackHeader extends StatelessWidget {
  final VoidCallback onBack;
  final VoidCallback? onResetToHome;
  final String? title;
  final int stackDepth;
  final List<Widget> trailing;

  const ImmersiveBackHeader({
    super.key,
    required this.onBack,
    this.onResetToHome,
    this.title,
    this.stackDepth = 2,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cleanTitle = (title ?? '').trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            ImmersiveBackButton(onTap: onBack),
            if (stackDepth > 2 && onResetToHome != null) ...[
              const SizedBox(width: 2),
              Semantics(
                label: '回到首页',
                button: true,
                child: Tooltip(
                  message: '回到首页',
                  child: TvFocusable(
                    onTap: onResetToHome,
                    borderRadius: BorderRadius.circular(18),
                    scaleMultiplier: 1.08,
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(
                        Icons.home_outlined,
                        size: 20,
                        color: theme.colorScheme.onSurface.withOpacity(0.85),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (cleanTitle.isNotEmpty) ...[
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  cleanTitle,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ] else
              const Spacer(),
            ...trailing,
          ],
        ),
      ),
    );
  }
}
