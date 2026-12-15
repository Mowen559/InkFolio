import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/device/device_profile.dart';
import '../tv_focusable_card.dart';
import 'embedded_webview_chrome.dart';

/// TV 遥控器与全端方向键友好的内嵌 WebView 卡片容器 (EmbeddedWebviewTvFocusFrame)
///
/// 职责：
/// 1. 让 `x5_webview_single` 内嵌卡片纳入 `TvFocusable` 与 `TvNavigationScope` 寻焦体系；
/// 2. 在全端（TV / 手机 / 桌面模拟器）卡片模式下用 `ExcludeFocus` 屏蔽底层 `InAppWebView`
///    平台视图抢夺方向键或行内遍历焦点；
/// 3. 将 Left / Right / Enter 转发给内嵌页 JS 轮播导航（`__dcTvStep` / `__dcTvActivate`），
///    并放行 Up / Down 以便无缝上下离场或回到顶栏。
class EmbeddedWebviewTvFocusFrame extends StatefulWidget {
  final double height;
  final bool flushEdge;
  final Widget child;
  final InAppWebViewController? controller;
  final VoidCallback? onActivateFallback;
  final ValueChanged<int>? onTvStep;
  final VoidCallback? onTvActivate;
  final FocusNode? focusNode;

  const EmbeddedWebviewTvFocusFrame({
    super.key,
    required this.height,
    required this.child,
    this.flushEdge = false,
    this.controller,
    this.onActivateFallback,
    this.onTvStep,
    this.onTvActivate,
    this.focusNode,
  });

  @override
  State<EmbeddedWebviewTvFocusFrame> createState() =>
      _EmbeddedWebviewTvFocusFrameState();
}

class _EmbeddedWebviewTvFocusFrameState
    extends State<EmbeddedWebviewTvFocusFrame> {
  FocusNode? _ownedNode;
  FocusNode get _node => widget.focusNode ?? (_ownedNode ??= FocusNode(debugLabel: 'embedded-webview-card'));

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedWebviewTvFocusFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedNode)?.removeListener(_onFocusChanged);
      _node.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    _node.removeListener(_onFocusChanged);
    _ownedNode?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final active = _node.hasPrimaryFocus;
    final ctrl = widget.controller;
    if (ctrl != null) {
      unawaited(ctrl.evaluateJavascript(
        source: 'window.__dcTvFocus && window.__dcTvFocus($active);',
      ));
    }
  }

  void _stepWebview(int delta) {
    widget.onTvStep?.call(delta);
    final ctrl = widget.controller;
    if (ctrl != null) {
      unawaited(ctrl.evaluateJavascript(
        source: 'window.__dcTvStep && window.__dcTvStep($delta);',
      ));
    }
  }

  void _activateWebview() {
    if (widget.onTvActivate != null) {
      widget.onTvActivate!();
      return;
    }
    final ctrl = widget.controller;
    if (ctrl != null) {
      unawaited(ctrl.evaluateJavascript(
        source: 'window.__dcTvActivate && window.__dcTvActivate();',
      ));
      return;
    }
    widget.onActivateFallback?.call();
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _stepWebview(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _stepWebview(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    final theme = Theme.of(context);
    final isWideScreen = !widget.flushEdge && MediaQuery.of(context).size.width >= 600;
    final radius = isWideScreen ? BorderRadius.circular(16) : BorderRadius.zero;

    return TvFocusable(
      focusNode: _node,
      onTap: _activateWebview,
      onCustomKeyEvent: _handleKeyEvent,
      borderRadius: radius,
      scaleMultiplier: isTv ? 1.015 : 1.0,
      showFocusBorder: false,
      showFocusShadow: isTv,
      builder: (ctx, isFocused) {
        final frame = EmbeddedWebviewCardFrame(
          height: widget.height,
          flushEdge: widget.flushEdge,
          child: ExcludeFocus(excluding: true, child: widget.child),
        );
        if (!isFocused) return frame;
        return Stack(
          children: [
            frame,
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: widget.flushEdge
                      ? EdgeInsets.zero
                      : const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: theme.colorScheme.primary,
                      width: isTv ? 2.5 : 1.8,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
