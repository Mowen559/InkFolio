import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule_item.dart';
import '../../core/device/device_profile.dart';
import 'tv_focus_reveal.dart';

class TvFocusSnapshot {
  final String id;
  final String? action;
  final int order;
  final double offset;
  const TvFocusSnapshot(this.id, this.action, this.order, this.offset);
}

/// 由 HomePage 持有；快照仅含值，不跨路由保存 FocusNode/BuildContext。
class TvFocusMemoryController {
  final snapshots = <String, TvFocusSnapshot>{};
  _TvFocusMemoryScopeState? _active;
  void capture() => _active?._capture();
}

class TvFocusMemoryScope extends StatefulWidget {
  final String contextId;
  final TvFocusMemoryController controller;
  final ScrollController scrollController;
  final List<RuleItem> items;
  final bool ready;
  final Widget child;
  const TvFocusMemoryScope(
      {super.key,
      required this.contextId,
      required this.controller,
      required this.scrollController,
      required this.items,
      required this.ready,
      required this.child});
  static String itemId(RuleItem item) =>
      (item.extra['id'] ?? item.extra['key'] ?? '${item.colType.name}:${item.url ?? ''}:${item.title}').toString();
  @override
  State<TvFocusMemoryScope> createState() => _TvFocusMemoryScopeState();
}

class _MemoryHost extends InheritedWidget {
  final _TvFocusMemoryScopeState state;
  const _MemoryHost({required this.state, required super.child});
  @override
  bool updateShouldNotify(_MemoryHost old) => true;
}

class _TvFocusMemoryScopeState extends State<TvFocusMemoryScope> {
  final _entries = <String, FocusNode>{};
  bool _pending = true, _scheduled = false, _restoreCancelled = false;
  String? _lastId;
  int _epoch = 0;
  Map<String, int> get _orders =>
      {for (var i = 0; i < widget.items.length; i++) TvFocusMemoryScope.itemId(widget.items[i]): i};
  @override
  void initState() {
    super.initState();
    widget.controller._active = this;
    FocusManager.instance.addEarlyKeyEventHandler(_input);
  }

  KeyEventResult _input(KeyEvent event) {
    if (event is KeyDownEvent && _pending && ModalRoute.of(context)?.isCurrent != false) {
      _pending = false;
      _restoreCancelled = true;
      _epoch++;
    }
    return KeyEventResult.ignored;
  }

  @override
  void didUpdateWidget(covariant TvFocusMemoryScope old) {
    super.didUpdateWidget(old);
    if (old.contextId != widget.contextId) {
      _lastId = null;
      _restoreCancelled = false;
      _pending = true;
      _epoch++;
    }
    if (old.ready && !widget.ready) {
      _capture();
      _pending = true;
      _restoreCancelled = false;
      _epoch++;
    }
    if (!old.ready && widget.ready) _pending = !_restoreCancelled;
    if (_lastId != null && _lastId != 'hero' && old.items != widget.items && !_orders.containsKey(_lastId)) {
      _pending = true;
      _epoch++;
    }
    _schedule();
  }

  void _capture() {
    if (_lastId == null || _pending) return;
    final scroll = widget.scrollController;
    widget.controller.snapshots[widget.contextId] = TvFocusSnapshot(_lastId!,
        FocusManager.instance.primaryFocus?.debugLabel, _orders[_lastId] ?? 0, scroll.hasClients ? scroll.offset : 0);
  }

  void _focused(String id) {
    if (_pending) return;
    _lastId = id;
    _capture();
  }

  void _schedule() {
    if (!DeviceProfile.isTv(context) && TvFocusReveal.input != TvFocusIntent.directional) return;
    if (!_pending || !widget.ready || _scheduled) return;
    _scheduled = true;
    final epoch = _epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_pending || epoch != _epoch) return;
      final snapshot = widget.controller.snapshots[widget.contextId];
      final scroll = widget.scrollController;
      if (snapshot != null && scroll.hasClients && scroll.position.hasContentDimensions) {
        scroll.jumpTo(snapshot.offset.clamp(0, scroll.position.maxScrollExtent));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _restore(snapshot, epoch, 0));
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  List<FocusNode> _actions(FocusNode? node) => node == null
      ? []
      : node.traversalDescendants.where((n) => n.context != null && n.canRequestFocus && !n.skipTraversal).toList();

  void _restore(TvFocusSnapshot? snapshot, int epoch, int attempt) {
    if (!mounted || !_pending || epoch != _epoch || ModalRoute.of(context)?.isCurrent == false) return;
    final candidates = _entries.entries.where((e) => _actions(e.value).isNotEmpty).toList();
    if (candidates.isEmpty && attempt < 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restore(snapshot, epoch, attempt + 1));
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    if (candidates.isEmpty) return;
    final orders = _orders;
    candidates.sort((a, b) => ((orders[a.key] ?? -1) - (snapshot?.order ?? -1))
        .abs()
        .compareTo(((orders[b.key] ?? -1) - (snapshot?.order ?? -1)).abs()));
    final entry = candidates.firstWhere((e) => e.key == snapshot?.id, orElse: () => candidates.first);
    final actions = _actions(entry.value);
    final target = actions.firstWhere((n) => n.debugLabel == snapshot?.action, orElse: () => actions.first);
    _pending = false;
    _lastId = entry.key;
    TvFocusReveal.request(target, intent: snapshot == null ? TvFocusIntent.initial : TvFocusIntent.restore);
  }

  @override
  void dispose() {
    _capture();
    _epoch++;
    FocusManager.instance.removeEarlyKeyEventHandler(_input);
    if (widget.controller._active == this) widget.controller._active = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    return _MemoryHost(
        state: this,
        child: Listener(
            onPointerDown: (_) {
              _pending = false;
              _epoch++;
            },
            child: widget.child));
  }
}

/// 本身不可聚焦，只给真实子动作登记稳定内容标识。
class TvFocusItem extends StatefulWidget {
  final String id;
  final Widget child;
  const TvFocusItem({super.key, required this.id, required this.child});
  @override
  State<TvFocusItem> createState() => _TvFocusItemState();
}

class _TvFocusItemState extends State<TvFocusItem> {
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);
  _TvFocusMemoryScopeState? _owner;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _owner = context.dependOnInheritedWidgetOfExactType<_MemoryHost>()?.state;
    _owner?._entries[widget.id] = _node;
    _owner?._schedule();
  }

  @override
  void didUpdateWidget(covariant TvFocusItem old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _owner?._entries.remove(old.id);
      _owner?._entries[widget.id] = _node;
    }
  }

  @override
  void dispose() {
    if (_owner?._entries[widget.id] == _node) {
      _owner?._entries.remove(widget.id);
    }
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) _owner?._focused(widget.id);
      },
      child: widget.child);
}
