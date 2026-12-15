import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/tv_remote_key_mapper.dart';
import 'tv_focus_reveal.dart';

/// 方向导航不退回顺序遍历；同一行左右、相邻行上下，短行保留列意图。
class _DirectionalHistory {
  double? column;
  FocusNode? target;
}

/// A local region exposes real action nodes as entry points, never its backdrop.
class TvDirectionalRegion extends InheritedWidget {
  final FocusNode Function(TraversalDirection) entry;
  const TvDirectionalRegion(
      {super.key, required this.entry, required super.child});
  static TvDirectionalRegion? of(FocusNode node) =>
      node.context?.getInheritedWidgetOfExactType<TvDirectionalRegion>();
  @override
  bool updateShouldNotify(TvDirectionalRegion oldWidget) =>
      entry != oldWidget.entry;
}

class TvDirectionalTraversalPolicy extends FocusTraversalPolicy {
  final FocusNode? boundary;
  final _history = _DirectionalHistory();
  TvDirectionalTraversalPolicy({this.boundary});

  @override
  Iterable<FocusNode> sortDescendants(
          Iterable<FocusNode> descendants, FocusNode currentNode) =>
      ReadingOrderTraversalPolicy().sortDescendants(descendants, currentNode);

  @override
  FocusNode? findFirstFocusInDirection(
          FocusNode currentNode, TraversalDirection direction) =>
      ReadingOrderTraversalPolicy()
          .findFirstFocusInDirection(currentNode, direction);

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction,
      {TvDirectionalRegion? excludeRegion}) {
    final region = TvDirectionalRegion.of(currentNode);
    final nodes = (boundary?.descendants ??
            currentNode.nearestScope?.traversalDescendants ??
            <FocusNode>[])
        .where((n) =>
            n != currentNode &&
            n.canRequestFocus &&
            !n.skipTraversal &&
            isLaidOut(n) &&
            (excludeRegion == null ||
                TvDirectionalRegion.of(n) != excludeRegion) &&
            (TvDirectionalRegion.of(n) == null ||
                TvDirectionalRegion.of(n) == region ||
                TvDirectionalRegion.of(n)!.entry(direction) == n))
        .toList();
    if (!isLaidOut(currentNode)) return false;
    final rect = currentNode.rect;
    final vertical = direction == TraversalDirection.up ||
        direction == TraversalDirection.down;
    if (!vertical || _history.target != currentNode) {
      _history.column = rect.center.dx;
    }
    var candidates =
        nodes.where((n) => _ahead(rect, n.rect, direction)).toList();
    if (candidates.isEmpty && direction == TraversalDirection.up) {
      // 兜底：若顶部控件被透明顶栏略微遮挡 (>10px)，仍允许从滚动区最顶部向上切出到上方控件
      candidates = nodes.where((n) {
        final to = n.rect;
        return !_isSameRow(rect, to) &&
            to.center.dy < rect.center.dy - 4 &&
            to.top < rect.top - 2;
      }).toList();
    }
    if (candidates.isEmpty) return false;
    if (vertical && currentNode.context != null) {
      final scroll = Scrollable.maybeOf(currentNode.context!, axis: Axis.vertical);
      if (scroll != null) {
        final sameScroll = candidates
            .where((n) =>
                n.context != null &&
                Scrollable.maybeOf(n.context!, axis: Axis.vertical) == scroll)
            .toList();
        if (sameScroll.isNotEmpty) {
          candidates = sameScroll;
        }
      }
    }
    if (vertical) {
      final down = direction == TraversalDirection.down;
      final edge = candidates
          .map((n) => down ? n.rect.top : n.rect.bottom)
          .reduce((a, b) => down ? math.min(a, b) : math.max(a, b));
      candidates.removeWhere(
          (n) => ((down ? n.rect.top : n.rect.bottom) - edge).abs() > 10);
      candidates.sort((a, b) => (a.rect.center.dx - _history.column!)
          .abs()
          .compareTo((b.rect.center.dx - _history.column!).abs()));
    } else {
      candidates.sort((a, b) => (a.rect.center.dx - rect.center.dx)
          .abs()
          .compareTo((b.rect.center.dx - rect.center.dx).abs()));
    }
    _history.target = candidates.first;
    TvFocusReveal.request(_history.target!);
    return true;
  }

  static bool isLaidOut(FocusNode node) {
    final object = node.context?.findRenderObject();
    return object is RenderBox &&
        object.attached &&
        object.hasSize &&
        !object.size.isEmpty;
  }

  static bool _isSameRow(Rect from, Rect to) {
    final overlap =
        math.min(from.bottom, to.bottom) - math.max(from.top, to.top);
    return overlap > math.min(from.height, to.height) * .5;
  }

  static bool _ahead(Rect from, Rect to, TraversalDirection direction) {
    final sameRow = _isSameRow(from, to);
    return switch (direction) {
      TraversalDirection.left => sameRow && to.center.dx < from.center.dx - 1,
      TraversalDirection.right => sameRow && to.center.dx > from.center.dx + 1,
      TraversalDirection.up => !sameRow && to.bottom <= from.top + 10,
      TraversalDirection.down => !sameRow && to.top >= from.bottom - 10,
    };
  }

  static KeyEventResult move(FocusNode node, KeyEvent event,
      {bool leaveRegion = false}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final direction = TvFocusReveal.direction(event.logicalKey);
    if (direction == null) return KeyEventResult.ignored;
    final policy = node.context == null
        ? null
        : FocusTraversalGroup.maybeOf(node.context!);
    if (policy is TvDirectionalTraversalPolicy) {
      policy.inDirection(node, direction,
          excludeRegion: leaveRegion ? TvDirectionalRegion.of(node) : null);
    } else {
      TvDirectionalTraversalPolicy().inDirection(node, direction,
          excludeRegion: leaveRegion ? TvDirectionalRegion.of(node) : null);
    }
    return KeyEventResult.handled;
  }
}

class TvNavigationScope extends StatefulWidget {
  final Widget child;
  final VoidCallback? onBack;
  final FocusScopeNode? scopeNode;
  const TvNavigationScope(
      {super.key, required this.child, this.onBack, this.scopeNode});
  @override
  State<TvNavigationScope> createState() => _TvNavigationScopeState();
}

class _TvNavigationScopeState extends State<TvNavigationScope> {
  final _boundary = FocusNode(skipTraversal: true, canRequestFocus: false);
  late final _policy = TvDirectionalTraversalPolicy(boundary: _boundary);
  @override
  void dispose() {
    _boundary.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.onBack != null &&
        TvRemoteKeyMapper.isBackKey(event.logicalKey)) {
      if (event is KeyDownEvent) widget.onBack!();
      return KeyEventResult.handled;
    }
    final node = FocusManager.instance.primaryFocus;
    final editor = node?.context?.findAncestorStateOfType<EditableTextState>();
    if (editor != null &&
        (View.of(editor.context).viewInsets.bottom > 0 ||
            editor.widget.controller.value.composing.isValid &&
                !editor.widget.controller.value.composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    return node == null
        ? KeyEventResult.ignored
        : TvDirectionalTraversalPolicy.move(node, event);
  }

  @override
  Widget build(BuildContext context) {
    final child = FocusTraversalGroup(
        policy: _policy,
        child: Focus(
            focusNode: _boundary,
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _key,
            child: widget.child));
    return widget.scopeNode == null
        ? child
        : FocusScope(node: widget.scopeNode, autofocus: true, child: child);
  }
}
