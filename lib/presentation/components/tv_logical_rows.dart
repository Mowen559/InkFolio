import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tv_focus_navigation.dart';
import 'tv_focus_reveal.dart';

class TvLogicalRows extends StatefulWidget {
  final Widget child;
  const TvLogicalRows({super.key, required this.child});
  @override
  State<TvLogicalRows> createState() => _TvLogicalRowsState();
}

class _RowsHost extends InheritedWidget {
  final _TvLogicalRowsState state;
  const _RowsHost({required this.state, required super.child});
  @override
  bool updateShouldNotify(_RowsHost old) => false;
}

class _TvLogicalRowsState extends State<TvLogicalRows> {
  final rows = <int, FocusNode>{};
  int _epoch = 0;
  double? _column;
  FocusNode? _lastTarget;
  List<FocusNode> actions(int index) =>
      rows[index]
          ?.traversalDescendants
          .where((n) =>
              n.canRequestFocus &&
              !n.skipTraversal &&
              TvDirectionalTraversalPolicy.isLaidOut(n))
          .toList() ??
      [];

  void move(int index, int count, int step, FocusNode from, KeyEvent event, BuildContext rowContext) {
    final epoch = ++_epoch;
    if (_lastTarget != from) _column = from.rect.center.dx;
    void fallbackUp() {
      if (step < 0 && from.context != null) {
        TvDirectionalTraversalPolicy.move(from, event);
      }
    }
    void locate(int target, int attempt) {
      if (!mounted || epoch != _epoch) return;
      if (target < 0) {
        fallbackUp();
        return;
      }
      if (target >= count) return;
      final candidates = actions(target);
      if (candidates.isNotEmpty) {
        candidates.sort((a, b) => (a.rect.center.dx - _column!).abs().compareTo((b.rect.center.dx - _column!).abs()));
        _lastTarget = candidates.first;
        TvFocusReveal.request(candidates.first);
        return;
      }
      if (rows.containsKey(target)) {
        locate(target + step, 0);
        return;
      }
      if (attempt >= 4 || !rowContext.mounted) {
        fallbackUp();
        return;
      }
      final scroll = Scrollable.maybeOf(rowContext);
      if (scroll == null || !scroll.position.hasContentDimensions) {
        fallbackUp();
        return;
      }
      final height = (rowContext.findRenderObject() as RenderBox?)?.size.height ?? 100;
      final jump = math.max(height, scroll.position.viewportDimension * 0.45);
      final position = scroll.position;
      final next = (position.pixels + step * jump).clamp(position.minScrollExtent, position.maxScrollExtent);
      if ((next - position.pixels).abs() < 0.5) {
        if (step < 0 && target > 0) {
          locate(target + step, 0);
        } else {
          fallbackUp();
        }
        return;
      }
      position.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback((_) => locate(target, attempt + 1));
    }

    locate(index + step, 0);
  }

  @override
  Widget build(BuildContext context) => _RowsHost(state: this, child: widget.child);
}

class TvLogicalRow extends StatefulWidget {
  final int index, count;
  final Widget child;
  const TvLogicalRow({super.key, required this.index, required this.count, required this.child});
  @override
  State<TvLogicalRow> createState() => _TvLogicalRowState();
}

class _TvLogicalRowState extends State<TvLogicalRow> {
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);
  _TvLogicalRowsState? _owner;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _owner = context.dependOnInheritedWidgetOfExactType<_RowsHost>()?.state;
    _owner?.rows[widget.index] = _node;
  }

  @override
  void didUpdateWidget(covariant TvLogicalRow old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      _owner?.rows.remove(old.index);
      _owner?.rows[widget.index] = _node;
    }
  }

  @override
  void dispose() {
    if (_owner?.rows[widget.index] == _node) _owner?.rows.remove(widget.index);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (_owner == null || event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key != LogicalKeyboardKey.arrowUp && key != LogicalKeyboardKey.arrowDown) return KeyEventResult.ignored;
        final up = key == LogicalKeyboardKey.arrowUp;
        if ((up && widget.index == 0) || (!up && widget.index == widget.count - 1)) return KeyEventResult.ignored;
        final from = FocusManager.instance.primaryFocus;
        if (from != null) {
          _owner!.move(widget.index, widget.count, up ? -1 : 1, from, event, context);
        }
        return KeyEventResult.handled;
      },
      child: widget.child);
}
