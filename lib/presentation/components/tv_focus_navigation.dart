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

  /// 在给定作用域内按阅读顺序查找首个真实可聚焦、已布局的非作用域控件
  static FocusNode? findFirstFocusable(FocusNode? scope) {
    if (scope == null) return null;
    final candidates = scope.traversalDescendants
        .where((n) =>
            n is! FocusScopeNode &&
            n.canRequestFocus &&
            !n.skipTraversal &&
            isLaidOut(n))
        .toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final dy = a.rect.top - b.rect.top;
      if (dy.abs() > 10) return dy.compareTo(0);
      return a.rect.left.compareTo(b.rect.left);
    });
    return candidates.first;
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction,
      {TvDirectionalRegion? excludeRegion}) {
    if (currentNode is FocusScopeNode || !isLaidOut(currentNode)) {
      final first = findFirstFocusable(boundary ?? currentNode.nearestScope);
      if (first != null) {
        _history.target = first;
        TvFocusReveal.request(first);
        return true;
      }
      return false;
    }
    final region = TvDirectionalRegion.of(currentNode);
    final nodes = (boundary?.descendants ??
            currentNode.nearestScope?.traversalDescendants ??
            <FocusNode>[])
        .where((n) =>
            n != currentNode &&
            _isTraversableWithin(n, boundary) &&
            isLaidOut(n) &&
            (excludeRegion == null ||
                TvDirectionalRegion.of(n) != excludeRegion) &&
            (TvDirectionalRegion.of(n) == null ||
                TvDirectionalRegion.of(n) == region ||
                TvDirectionalRegion.of(n)!.entry(direction) == n))
        .toList();
    final rect = currentNode.rect;
    final vertical = direction == TraversalDirection.up ||
        direction == TraversalDirection.down;
    if (!vertical || _history.target != currentNode) {
      _history.column = rect.center.dx;
    }
    final fromScroll = (vertical && currentNode.context != null)
        ? Scrollable.maybeOf(currentNode.context!, axis: Axis.vertical)
        : null;
    final candidates =
        _collectCandidates(nodes, rect, direction, fromScroll);
    if (candidates.isEmpty) return false;
    _sortCandidates(candidates, rect, direction);
    final next = candidates.first;
    _history.target = next;
    final editable = next.context?.findAncestorStateOfType<EditableTextState>();
    if (editable != null) {
      // Ensure valid selection before focus so EditableText._adjustedSelectionWhenFocused
      // does not call _handleSelectionChanged -> requestKeyboard() and bypass consumeKeyboardToken().
      final controller = editable.widget.controller;
      if (!controller.value.selection.isValid) {
        controller.selection = TextSelection.collapsed(offset: controller.text.length);
      }
      TvFocusReveal.markDirectionalArrival(next);
    }
    TvFocusReveal.request(next);
    return true;
  }

  static bool _isTraversableWithin(FocusNode node, FocusNode? boundary) {
    if (!node.canRequestFocus || node.skipTraversal) return false;
    var parent = node.parent;
    while (parent != null && parent != boundary) {
      if (!parent.descendantsAreFocusable || !parent.descendantsAreTraversable) {
        return false;
      }
      parent = parent.parent;
    }
    return true;
  }

  List<FocusNode> _collectCandidates(List<FocusNode> nodes, Rect rect,
      TraversalDirection direction, ScrollableState? fromScroll) {
    var candidates =
        nodes.where((n) => _ahead(rect, n.rect, direction)).toList();
    if (fromScroll != null) {
      final sameScroll =
          candidates.where((n) => _sameVerticalScroll(n, fromScroll)).toList();
      if (sameScroll.isNotEmpty) {
        candidates = sameScroll;
      }
    }
    if (candidates.isEmpty && direction == TraversalDirection.up) {
      candidates = nodes.where((n) {
        final to = n.rect;
        if (!_isSameRow(rect, to) &&
            to.center.dy < rect.center.dy - 4 &&
            to.top < rect.top - 2) {
          return true;
        }
        return _isScrollHeaderExit(fromScroll, rect, n);
      }).toList();
    }
    return candidates;
  }

  void _sortCandidates(
      List<FocusNode> candidates, Rect rect, TraversalDirection direction) {
    if (direction == TraversalDirection.up ||
        direction == TraversalDirection.down) {
      final down = direction == TraversalDirection.down;
      final edge = candidates
          .map((n) => down ? n.rect.top : n.rect.bottom)
          .reduce((a, b) => down ? math.min(a, b) : math.max(a, b));
      candidates.removeWhere(
          (n) => ((down ? n.rect.top : n.rect.bottom) - edge).abs() > 10);
      candidates.sort((a, b) => (a.rect.center.dx - _history.column!)
          .abs()
          .compareTo((b.rect.center.dx - _history.column!).abs()));
      return;
    }
    candidates.sort((a, b) => (a.rect.center.dx - rect.center.dx)
        .abs()
        .compareTo((b.rect.center.dx - rect.center.dx).abs()));
  }

  static bool _sameVerticalScroll(FocusNode node, ScrollableState scroll) =>
      node.context != null &&
      Scrollable.maybeOf(node.context!, axis: Axis.vertical) == scroll;

  static bool _isScrollHeaderExit(
      ScrollableState? fromScroll, Rect fromRect, FocusNode candidate) {
    if (fromScroll == null || _sameVerticalScroll(candidate, fromScroll)) {
      return false;
    }
    final scrollBox = fromScroll.context.findRenderObject();
    if (scrollBox is! RenderBox || !scrollBox.attached || !scrollBox.hasSize) {
      return false;
    }
    final scrollTopLeft = scrollBox.localToGlobal(Offset.zero);
    final to = candidate.rect;
    // 允许高海报/通顶英雄或回滚动画期间处于顶栏纵向区域内的节点向上切出到顶栏，同时排除底部导航栏
    return to.top <= scrollTopLeft.dy + 110 &&
        to.center.dy < scrollTopLeft.dy + scrollBox.size.height * 0.45 &&
        to.center.dy < fromRect.bottom - 4;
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
    if (TvFocusReveal.direction(event.logicalKey) != null &&
        (node == null || node is FocusScopeNode)) {
      final first = TvDirectionalTraversalPolicy.findFirstFocusable(
        widget.scopeNode ?? _boundary,
      );
      if (first != null) {
        TvFocusReveal.request(first);
        return KeyEventResult.handled;
      }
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
