import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tv_focus_viewport.dart';

enum TvFocusIntent { initial, directional, pointer, restore }

/// 只记录输入来源，不持有路由、Context 或页面 FocusNode。
class TvFocusReveal {
  static TvFocusIntent input = TvFocusIntent.initial;
  static final _requests = Expando<TvFocusIntent>();
  static final _directionalInputArrivals = Expando<bool>();
  static int _clients = 0;

  static void attach() {
    if (_clients++ != 0) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  static void detach() {
    if (--_clients != 0) return;
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    input = TvFocusIntent.initial;
  }

  static bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (direction(event.logicalKey) != null ||
          event.logicalKey == LogicalKeyboardKey.tab) {
        input = TvFocusIntent.directional;
      }
    }
    return false;
  }

  static void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) input = TvFocusIntent.pointer;
  }

  static TraversalDirection? direction(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowUp) return TraversalDirection.up;
    if (key == LogicalKeyboardKey.arrowDown) return TraversalDirection.down;
    if (key == LogicalKeyboardKey.arrowLeft) return TraversalDirection.left;
    if (key == LogicalKeyboardKey.arrowRight) return TraversalDirection.right;
    return null;
  }

  static void request(FocusNode node,
      {TvFocusIntent intent = TvFocusIntent.directional}) {
    if (node.context == null || !node.canRequestFocus) return;
    _requests[node] = intent;
    node.requestFocus();
    // Must consume after requestFocus(), which sets _hasKeyboardToken = true.
    if (_directionalInputArrivals[node] == true) {
      node.consumeKeyboardToken();
    }
  }

  static void markDirectionalArrival(FocusNode node) {
    _directionalInputArrivals[node] = true;
  }

  static bool takeDirectionalArrival(FocusNode node) {
    final hit = _directionalInputArrivals[node] == true;
    _directionalInputArrivals[node] = null;
    return hit;
  }

  static TvFocusIntent takeIntent(FocusNode node) {
    final intent = _requests[node] ?? input;
    _requests[node] = null;
    return intent;
  }

  /// 仅移动最近的滚动容器；已可见、点击和原位恢复均不居中。
  static void reveal(BuildContext context, {bool animate = true}) {
    final object = context.findRenderObject();
    if (object == null || !object.attached) return;
    // A horizontal thumbnail viewport must not prevent vertical page reveal.
    for (final axis in Axis.values) {
      final scroll = Scrollable.maybeOf(context, axis: axis);
      if (scroll != null) _revealAxis(context, object, scroll, axis, animate);
    }
  }

  static void _revealAxis(BuildContext context, RenderObject object,
      ScrollableState scroll, Axis axis, bool animate) {
    final resolved = focusViewport(object, scroll);
    if (resolved == null || !scroll.position.hasContentDimensions) return;
    final viewport = resolved.viewport, position = scroll.position;
    final top = axis == Axis.vertical
        ? TvFocusViewport.obscuredTop(context, resolved.box)
        : 0.0;
    final reversed = axisDirectionIsReversed(position.axisDirection);
    final start =
        viewport.getOffsetToReveal(object, 0).offset - (reversed ? 0 : top);
    final end =
        viewport.getOffsetToReveal(object, 1).offset + (reversed ? top : 0);
    final low = start < end ? start : end, high = start > end ? start : end;
    final target = (start > end ? position.pixels.clamp(low, high) : start)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < 1) return;
    final reducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!animate || reducedMotion) {
      position.jumpTo(target);
    } else {
      position.animateTo(target,
          duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
    }
  }
}
