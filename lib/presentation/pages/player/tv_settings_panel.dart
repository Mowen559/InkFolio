import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../components/tv_focusable_card.dart';
import '../../components/tv_focus_navigation.dart';
import '../../components/tv_focus_reveal.dart';
import 'tv_settings_models.dart';

part 'tv_settings_panel_layout.dart';

class TvSettingsPanel extends StatefulWidget {
  final String title;
  final List<TvSettingGroup> groups;
  final TvSettingsMemory memory;
  final bool focusSelected, closeOnActivate;
  final bool Function()? canApply;
  const TvSettingsPanel(
      {super.key,
      required this.title,
      required this.groups,
      required this.memory,
      this.focusSelected = false,
      this.closeOnActivate = false,
      this.canApply});
  @override
  State<TvSettingsPanel> createState() => _TvSettingsPanelState();
}

class _TvSettingsPanelState extends State<TvSettingsPanel> {
  final _scope = FocusScopeNode(debugLabel: 'player-settings-modal');
  final _close = FocusNode(debugLabel: 'settings-close');
  final _scroll = ScrollController();
  final _nodes = <String, FocusNode>{};
  late int _category = widget.groups.isEmpty
      ? 0
      : widget.memory.category.clamp(0, widget.groups.length - 1);
  bool _busy = false;
  int _epoch = 0, _lastStep = 0;
  String? _error;
  FocusNode _node(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: id));
  List<TvSettingEntry> get _entries =>
      widget.groups.isEmpty ? const [] : widget.groups[_category].entries;
  double get _rowExtent =>
      math.max(88, 76 * MediaQuery.textScalerOf(context).scale(1));
  List<int> get _enabled => [
        for (var i = 0; i < _entries.length; i++)
          if (_entries[i].enabled) i
      ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.groups.isEmpty) {
        TvFocusReveal.request(_close, intent: TvFocusIntent.initial);
        return;
      }
      final selected =
          _entries.indexWhere((e) => e.isSelected?.call() ?? false);
      final remembered =
          _entries.indexWhere((e) => e.id == widget.memory.focusedEntry);
      if (widget.focusSelected && selected >= 0) {
        _focusRow(selected);
      } else if (remembered >= 0 && _entries[remembered].enabled) {
        _focusRow(remembered);
      } else {
        TvFocusReveal.request(_node('settings-category-$_category'),
            intent: TvFocusIntent.initial);
      }
    });
  }

  @override
  void dispose() {
    _epoch++;
    _scope.dispose();
    _scroll.dispose();
    _close.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _focusRow(int index) {
    if (!_entries[index].enabled) return;
    final epoch = ++_epoch;
    widget.memory.rows[_category] = index;
    widget.memory.focusedEntry = _entries[index].id;
    if (_scroll.hasClients) {
      final top = index * _rowExtent;
      final next = top < _scroll.offset
          ? top
          : top + _rowExtent >
                  _scroll.offset + _scroll.position.viewportDimension
              ? top + _rowExtent - _scroll.position.viewportDimension
              : _scroll.offset;
      _scroll.jumpTo(next.clamp(0, _scroll.position.maxScrollExtent));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && epoch == _epoch) {
        TvFocusReveal.request(_node(_entries[index].id));
      }
    });
    setState(() {});
  }

  void _enterOptions() {
    final enabled = _enabled;
    if (enabled.isEmpty) return;
    final remembered = widget.memory.rows[_category] ?? enabled.first;
    _focusRow(enabled.contains(remembered) ? remembered : enabled.first);
  }

  void _selectCategory(int index) {
    _epoch++;
    setState(() {
      _category = index;
      _error = null;
    });
    widget.memory.category = index;
    widget.memory.focusedEntry = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    TvFocusReveal.request(_node('settings-category-$index'));
  }

  KeyEventResult _categoryKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index < widget.groups.length) _enterOptions();
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final next = index + (key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      if (next >= 0 && next < widget.groups.length) {
        _selectCategory(next);
      } else if (next == widget.groups.length) { TvFocusReveal.request(_close); }
    } else if (key != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _apply(TvSettingAction? action) async {
    if (widget.canApply?.call() == false) {
      setState(() => _error = '播放内容已切换，请重新打开设置');
      return;
    }
    if (_busy || action == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted && widget.canApply?.call() == false) { setState(() => _error = '播放内容已切换，请重新打开设置'); return; }
      if (mounted &&
          widget.closeOnActivate &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '未能应用设置，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  KeyEventResult _rowKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey, entry = _entries[index];
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final enabled = _enabled, current = _enabled.indexOf(index);
      final next = current + (key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      if (next >= 0 && next < enabled.length) _focusRow(enabled[next]);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (entry.onStep != null) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (event is KeyDownEvent || now - _lastStep >= 90) {
          _lastStep = now;
          unawaited(_apply(() =>
              entry.onStep!(key == LogicalKeyboardKey.arrowLeft ? -1 : 1)));
        }
      } else if (key == LogicalKeyboardKey.arrowLeft) {
        widget.memory.focusedEntry = null;
        TvFocusReveal.request(_node('settings-category-$_category'));
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => _buildPanel(context);
}
