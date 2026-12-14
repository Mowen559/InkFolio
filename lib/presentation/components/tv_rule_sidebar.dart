import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';
import 'tv_focusable_card.dart';
import 'tv_focus_navigation.dart';
import 'tv_focus_reveal.dart';
import 'hiker_sidebar_quick_actions.dart';
import 'hiker_sidebar_profile_entry.dart';

typedef _RuleRow = ({String id, String title, HikerRule? rule});

/// TV 侧栏保持固定行高，从逻辑索引定位尚未构建的规则，而非跳到远端按钮。
class TvRuleSidebar extends StatefulWidget {
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final String Function(HikerRule) groupName, categoryName;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onRefresh, onManage;
  final VoidCallback onOpenCloudPassport;
  final VoidCallback onSettings, onHistory;
  final VoidCallback onDownloads;
  final VoidCallback? onClose;
  final bool autofocus;
  const TvRuleSidebar(
      {super.key,
      required this.rules,
      this.currentRule,
      required this.groupName,
      required this.categoryName,
      required this.onSelectRule,
      required this.onRefresh,
      required this.onManage,
      required this.onOpenCloudPassport,
      required this.onSettings,
      required this.onHistory,
      required this.onDownloads,
      this.onClose,
      this.autofocus = false});
  @override
  State<TvRuleSidebar> createState() => _TvRuleSidebarState();
}

class _TvRuleSidebarState extends State<TvRuleSidebar> {
  final _scroll = ScrollController();
  final _search = FocusNode(debugLabel: 'sidebar-search');
  final _close = FocusNode(debugLabel: 'sidebar-close');
  final _actionNodes = List.generate(4, (i) => FocusNode(debugLabel: 'sidebar-action-$i'));
  final _nodes = <String, FocusNode>{};
  final _collapsed = <String>{};
  String _query = '', _category = '全部';
  int _epoch = 0;
  FocusNode _node(String id) => _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'sidebar-$id'));
  List<String> get _categories => ['全部', ...widget.rules.map(widget.categoryName).toSet()];
  List<_RuleRow> get _rows {
    final groups = <String, List<HikerRule>>{};
    for (final rule in widget.rules) {
      if (rule.type == 'rule_interface' || rule.type == 'sub_rule') continue;
      if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule)) continue;
      if (_category != '全部' && widget.categoryName(rule) != _category) continue;
      if (!'${rule.title} ${rule.author} ${rule.group}'.toLowerCase().contains(_query.toLowerCase().trim())) continue;
      groups.putIfAbsent(widget.groupName(rule), () => []).add(rule);
    }
    return [
      for (final entry in groups.entries) ...[
        (id: 'group-${entry.key}', title: entry.key, rule: null),
        if (!_collapsed.contains(entry.key))
          for (final rule in entry.value) (id: 'rule-${rule.id}', title: rule.title, rule: rule),
      ]
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _epoch != 0) return;
        final index = _rows.indexWhere((row) => row.rule?.id == widget.currentRule?.id && row.rule != null);
        if (_rows.isEmpty) {
          TvFocusReveal.request(_actionNodes.first, intent: TvFocusIntent.initial);
        } else {
          _focusRow(index < 0 ? _rows.indexWhere((r) => r.rule != null).clamp(0, _rows.length - 1) : index);
        }
      });
    }
  }

  @override
  void dispose() {
    _epoch++;
    _scroll.dispose();
    _search.dispose();
    _close.dispose();
    for (final node in _actionNodes) {
      node.dispose();
    }
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _focusRow(int index) {
    final rows = _rows;
    if (index < 0 || index >= rows.length) return;
    final epoch = ++_epoch;
    final target = _node(rows[index].id);
    if (_scroll.hasClients) {
      final top = index * 64.0, bottom = (index + 1) * 64.0;
      final current = _scroll.offset, height = _scroll.position.viewportDimension;
      final offset = top < current
          ? top
          : bottom > current + height
              ? bottom - height
              : current;
      _scroll.jumpTo(offset.clamp(0, _scroll.position.maxScrollExtent));
    }
    void request(int attempt) {
      if (!mounted || epoch != _epoch) return;
      if (target.context != null) {
        TvFocusReveal.request(target);
      } else if (attempt < 2) {
        WidgetsBinding.instance.addPostFrameCallback((_) => request(attempt + 1));
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => request(0));
    setState(() {});
  }

  KeyEventResult _rowKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final direction = TvFocusReveal.direction(event.logicalKey);
    if (direction == null) return KeyEventResult.ignored;
    if (direction == TraversalDirection.up) {
      if (index == 0) {
        TvFocusReveal.request(_node('category-$_category'));
      } else {
        _focusRow(index - 1);
      }
    } else if (direction == TraversalDirection.down) {
      if (index + 1 < _rows.length) {
        _focusRow(index + 1);
      } else {
        TvFocusReveal.request(_close);
      }
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _categoryKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey, categories = _categories;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_rows.isNotEmpty) {
        _focusRow(0);
      } else {
        TvFocusReveal.request(_actionNodes.first);
      }
    } else if (key == LogicalKeyboardKey.arrowUp) {
      TvFocusReveal.request(_actionNodes.last);
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      final next = index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      if (next >= 0 && next < categories.length) {
        TvFocusReveal.request(_node('category-${categories[next]}'));
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _ruleTile(_RuleRow row, int index) {
    final selected = row.rule != null && row.rule!.id == widget.currentRule?.id;
    final color = Theme.of(context).colorScheme;
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: TvFocusable(
            key: ValueKey(row.id),
            focusNode: _node(row.id),
            scaleMultiplier: 1,
            onCustomKeyEvent: (_, event) => _rowKey(index, event),
            onTap: () {
              if (row.rule != null) {
                widget.onSelectRule(row.rule!);
                return;
              }
              setState(() => _collapsed.contains(row.title) ? _collapsed.remove(row.title) : _collapsed.add(row.title));
            },
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: selected ? color.primaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(
                      row.rule == null
                          ? (_collapsed.contains(row.title) ? Icons.chevron_right : Icons.expand_more)
                          : Icons.apps_rounded,
                      size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(row.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
                  if (selected) Icon(Icons.check, color: color.primary, size: 20),
                ]))));
  }

  Widget _categoryBar(List<String> categories) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        for (var i = 0; i < categories.length; i++)
          Padding(
              padding: const EdgeInsets.only(right: 14),
              child: TvFocusable(
                  focusNode: _node('category-${categories[i]}'),
                  scaleMultiplier: 1,
                  onCustomKeyEvent: (_, event) => _categoryKey(i, event),
                  onTap: () {
                    _epoch++;
                    setState(() => _category = categories[i]);
                  },
                  child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(categories[i] + (_category == categories[i] ? ' ✓' : '')))))
      ]));

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return TvNavigationScope(
        child: Column(children: [
      AnimatedBuilder(
        animation: CloudAuthService.instance,
        builder: (context, _) {
          if (CloudAuthService.instance.isOfflineOnlyMode) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: HikerSidebarProfileEntry(onTap: widget.onOpenCloudPassport),
          );
        },
      ),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(children: [
            Expanded(
                child: TextField(
                    focusNode: _search,
                    style: const TextStyle(fontSize: 15),
                    decoration:
                        const InputDecoration(hintText: '搜索小程序、作者或分组', border: OutlineInputBorder(), isDense: true),
                    onChanged: (value) {
                      _epoch++;
                      setState(() => _query = value);
                    })),
            const SizedBox(width: 10),
            TvFocusable(
                onTap: widget.onRefresh, child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.refresh))),
          ])),
      Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: HikerSidebarQuickActions(
            focusNodes: _actionNodes,
            onOpenRuleManager: widget.onManage,
            onOpenHistory: widget.onHistory,
            onOpenSettings: widget.onSettings,
            onOpenDownloads: widget.onDownloads,
          )),
      _categoryBar(_categories),
      Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('未找到符合条件的小程序'))
              : ListView.builder(
                  controller: _scroll,
                  itemExtent: 64,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: rows.length,
                  itemBuilder: (_, index) => _ruleTile(rows[index], index))),
      Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('已就绪 ${widget.rules.length} 款小程序', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            if (widget.onClose != null)
              TvFocusable(
                  focusNode: _close,
                  onTap: widget.onClose,
                  child: const Padding(padding: EdgeInsets.all(8), child: Text('返回主页'))),
          ])),
    ]));
  }
}
