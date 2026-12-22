import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'dsl_resource_pack_edit_sheet.dart';

/// 按导入订阅包自动折叠分组的源列表视图（解决 TVBox / CatVod 大包百条平铺难管理痛点）
class GroupedSourceListView extends StatefulWidget {
  final List<ToolkitResourceEntry> entries;
  final List<DslResourcePack> packs;
  final Widget Function(List<ToolkitResourceEntry> list, int index) rowBuilder;
  final Future<void> Function() onChanged;
  final Future<void> Function(List<ToolkitResourceEntry> targets)? onProbeGroup;
  final void Function(List<ToolkitResourceEntry> members, bool selectAll)? onToggleSelectGroup;
  final Set<String> selectedIds;

  const GroupedSourceListView({
    super.key,
    required this.entries,
    required this.packs,
    required this.rowBuilder,
    required this.onChanged,
    this.onProbeGroup,
    this.onToggleSelectGroup,
    this.selectedIds = const {},
  });

  /// 纯函数：将源列表按 `packId` 归组（保持原始顺序），返回 `(packs, loose)`
  static ({
    List<({String key, DslResourcePack? pack, List<ToolkitResourceEntry> members})> packGroups,
    List<ToolkitResourceEntry> loose,
  }) partitionByPack(List<ToolkitResourceEntry> entries, List<DslResourcePack> packs) {
    final packById = {for (final p in packs) p.id: p};
    final grouped = <String, List<ToolkitResourceEntry>>{};
    final loose = <ToolkitResourceEntry>[];
    for (final e in entries) {
      final pid = e.packId.trim();
      if (pid.isEmpty) {
        loose.add(e);
      } else {
        grouped.putIfAbsent(pid, () => <ToolkitResourceEntry>[]).add(e);
      }
    }
    final packGroups = [
      for (final entry in grouped.entries)
        (key: entry.key, pack: packById[entry.key], members: entry.value),
    ];
    return (packGroups: packGroups, loose: loose);
  }

  @override
  State<GroupedSourceListView> createState() => _GroupedSourceListViewState();
}

class _GroupedSourceListViewState extends State<GroupedSourceListView> {
  final Set<String> _expandedKeys = {};
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matches(ToolkitResourceEntry e, String q) =>
      e.title.toLowerCase().contains(q) ||
      e.group.toLowerCase().contains(q) ||
      e.baseUrl.toLowerCase().contains(q);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.entries
        : widget.entries.where((e) => _matches(e, q)).toList(growable: false);

    final parts = GroupedSourceListView.partitionByPack(filtered, widget.packs);
    final hasAnyPack = parts.packGroups.isNotEmpty;
    final showSearch = widget.entries.length > 8;

    Widget buildSearchBar() => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: '搜索源名称或地址（共 ${widget.entries.length} 条，自动展开匹配包）',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 17),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        );

    // 没有任何订阅包时直接平铺渲染，保持极简体验
    if (!hasAnyPack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showSearch) buildSearchBar(),
          for (var i = 0; i < filtered.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            widget.rowBuilder(filtered, i),
          ],
        ],
      );
    }

    Widget buildPackCard(({String key, DslResourcePack? pack, List<ToolkitResourceEntry> members}) grp) {
      final members = grp.members;
      final enabledCount = members.where((e) => e.enabled).length;
      final allEnabled = enabledCount == members.length && members.isNotEmpty;
      final expanded = q.isNotEmpty || _expandedKeys.contains(grp.key);
      final title = grp.pack?.title ?? grp.key;
      final subtitle = grp.pack != null
          ? (grp.pack!.subscriptionUrl.isNotEmpty ? grp.pack!.subscriptionUrl : grp.pack!.badgeLabel)
          : '导入分组';
      final allSelected =
          widget.onToggleSelectGroup != null && members.isNotEmpty && members.every((e) => widget.selectedIds.contains(e.id));

      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1D2028) : theme.colorScheme.surfaceContainerHighest.withOpacity(0.32),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: expanded ? accent.withOpacity(0.38) : Colors.grey.withOpacity(0.20)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: ValueKey('source_pack_header_${grp.key}'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() {
                if (!_expandedKeys.add(grp.key)) _expandedKeys.remove(grp.key);
              }),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Row(
                  children: [
                    Icon(Icons.inventory_2_outlined, size: 19, color: accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: accent.withOpacity(isDark ? 0.22 : 0.11),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '$enabledCount/${members.length} 启用',
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: accent),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: theme.hintColor),
                          ),
                        ],
                      ),
                    ),
                    if (grp.pack != null)
                      IconButton(
                        tooltip: '管理订阅包（更新 / 改名 / 整包删除）',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                        icon: Icon(Icons.edit_note_rounded, size: 19, color: theme.hintColor),
                        onPressed: () async {
                          final changed = await DslResourcePackEditSheet.show(
                            context,
                            grp.pack!,
                            memberCount: members.length,
                          );
                          if (changed) await widget.onChanged();
                        },
                      ),
                    Transform.scale(
                      scale: 0.78,
                      child: Switch.adaptive(
                        value: allEnabled,
                        onChanged: (next) async {
                          await DslResourceSourceStore.setEnabledBatch(
                            members.map((e) => e.id).toSet(),
                            next,
                          );
                          await widget.onChanged();
                        },
                      ),
                    ),
                    Icon(
                      expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 20,
                      color: theme.hintColor,
                    ),
                  ],
                ),
              ),
            ),
            if (expanded) ...[
              const Divider(height: 1),
              if (widget.onToggleSelectGroup != null || widget.onProbeGroup != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                  child: Row(
                    children: [
                      if (widget.onToggleSelectGroup != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: () => widget.onToggleSelectGroup!(members, !allSelected),
                          icon: Icon(
                            allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
                            size: 16,
                          ),
                          label: Text(allSelected ? '取消本组全选' : '全选本组', style: const TextStyle(fontSize: 12)),
                        ),
                      if (widget.onProbeGroup != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: () => widget.onProbeGroup!(members),
                          icon: const Icon(Icons.speed_rounded, size: 16),
                          label: const Text('测速本组', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: Column(
                  children: [
                    for (var i = 0; i < members.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      widget.rowBuilder(members, i),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showSearch) buildSearchBar(),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('未找到匹配「${_query.trim()}」的源', style: TextStyle(color: theme.hintColor))),
          ),
        for (final grp in parts.packGroups) buildPackCard(grp),
        if (parts.loose.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
            child: Text(
              '独立源 (${parts.loose.length})',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.hintColor),
            ),
          ),
          for (var i = 0; i < parts.loose.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            widget.rowBuilder(parts.loose, i),
          ],
        ],
      ],
    );
  }
}
