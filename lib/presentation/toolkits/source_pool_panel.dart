import 'package:flutter/material.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/source_grant_store.dart';
import '../../core/toolkits/source_pool_share_codec.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'ad_rule_import_dialog.dart';
import 'dsl_resource_edit_dialog.dart';
import 'dsl_resource_manage_rows.dart';
import 'dsl_resource_pack_widgets.dart';
import 'grouped_source_list.dart';
import 'host_channel_create_dialog.dart';
import 'source_pool_export_dialog.dart';

/// 公共源池独立视图：仅管理用户导入的外部源（按域筛选、全局启停、彻底删除触发级联清理）
class SourcePoolPanel extends StatefulWidget {
  final List<ToolkitResourceEntry> allEntries;
  final List<DslResourcePack> allPacks;
  final Map<String, String> probeNotes;
  final bool probing;
  final Future<void> Function(List<ToolkitResourceEntry> targets) onProbe;
  final Future<void> Function() onChanged;

  const SourcePoolPanel({
    super.key,
    required this.allEntries,
    required this.allPacks,
    required this.probeNotes,
    required this.probing,
    required this.onProbe,
    required this.onChanged,
  });

  @override
  State<SourcePoolPanel> createState() => _SourcePoolPanelState();
}

class _SourcePoolPanelState extends State<SourcePoolPanel> {
  String _domainFilter = '';
  final Set<String> _selectedIds = {};

  List<ToolkitResourceEntry> get _poolEntries =>
      widget.allEntries.where((e) => !e.isAppContributed).toList(growable: false);

  List<ToolkitResourceEntry> get _visible {
    final pool = _poolEntries;
    if (_domainFilter.isEmpty) return pool;
    return pool.where((e) => e.effectiveDomain == _domainFilter).toList(growable: false);
  }

  Future<void> _deleteSelected(List<ToolkitResourceEntry> visible) async {
    final targets = _selectedIds.isEmpty ? const <String>{} : Set<String>.from(_selectedIds);
    if (targets.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从公共源池彻底删除'),
        content: Text('确定彻底删除选中的 ${targets.length} 条源吗？所有已授权小程序的对应引用将被同步清理。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await DslResourceSourceStore.removeMany(targets);
    await SourceGrantStore.onSourcesRemoved(targets);
    setState(() => _selectedIds.clear());
    await widget.onChanged();
  }

  Future<void> _openAddMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_link_rounded),
              title: const Text('新增自定义接口通道'),
              subtitle: const Text('手动配置 URL 模板、备用地址与角色，加入公共源池'),
              onTap: () => Navigator.pop(ctx, 'createChannel'),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_rounded),
              title: const Text('新增 / 导入去广告规则'),
              subtitle: const Text('作为播放器去广告增强插件，支持单条创建与 JSON 导入'),
              onTap: () => Navigator.pop(ctx, 'adRule'),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_2_rounded),
              title: const Text('从口令 / JSON 批量导入'),
              subtitle: const Text('支持云6oooole短口令、￥source_pool_v1￥ 与源包 JSON'),
              onTap: () => Navigator.pop(ctx, 'shareImport'),
            ),
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: const Text('完整导入 / 添加源向导'),
              subtitle: const Text('导入订阅包、脚本文件、网盘或目录'),
              onTap: () => Navigator.pop(ctx, 'wizard'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final bool changed;
    if (choice == 'createChannel') {
      changed = (await HostChannelCreateDialog.show(context, initialDomain: _domainFilter.isNotEmpty ? _domainFilter : 'audio')) != null;
    } else if (choice == 'adRule') {
      changed = (await AdRuleImportDialog.show(context)) > 0;
    } else if (choice == 'shareImport') {
      changed = await _importFromShareDialog();
    } else {
      changed = await DslHostBridge.handleOpenHost(context, 'toolkitAddResourceSheet');
    }
    if (changed) await widget.onChanged();
  }

  Future<void> _openExport(List<ToolkitResourceEntry> visible) async {
    final targets = _selectedIds.isNotEmpty
        ? visible.where((e) => _selectedIds.contains(e.id)).toList(growable: false)
        : visible;
    if (targets.isEmpty) return;
    final label = _selectedIds.isNotEmpty ? '已选源' : (_domainFilter.isNotEmpty ? '$_domainFilter 源池' : '公共源池');
    final jsonPayload = SourcePoolShareCodec.encodeSourcePoolJson(targets, packs: widget.allPacks);
    await SourcePoolExportDialog.show(
      context,
      title: label,
      itemCount: targets.length,
      jsonPayload: jsonPayload,
      suggestedFileName: 'mohai_sources_${DateTime.now().millisecondsSinceEpoch}.json',
      plazaCategory: _domainFilter == 'audio' ? 'audio' : (_domainFilter == 'video' ? 'video' : 'tool'),
    );
  }

  Future<bool> _importFromShareDialog() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('口令 / JSON 批量导入'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '粘贴 云6oooole/... 短口令、离线口令或脱敏 JSON',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('导入')),
        ],
      ),
    );
    ctrl.dispose();
    if (raw == null || raw.isEmpty) return false;
    final res = await SourcePoolShareCodec.importFromText(raw);
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(res.message)));
    }
    return res.ok;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF21242D) : theme.colorScheme.surfaceContainerLow;
    final pool = _poolEntries;
    final visible = _visible;
    final hasSel = _selectedIds.isNotEmpty;
    final allSel = visible.isNotEmpty && visible.every((e) => _selectedIds.contains(e.id));
    final usedPacks = visible.map((e) => e.packId.trim()).where((s) => s.isNotEmpty).toSet();
    final visiblePacks = widget.allPacks.where((p) => usedPacks.contains(p.id)).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('公共源池（全局资产）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text(
                      '此处停用或删除会影响所有已授权小程序（共 ${pool.length} 条外部源，不含程序自带通道）',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('source_pool_add_btn'),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('添加源'),
                onPressed: _openAddMenu,
              ),
            ],
          ),
        ),
        if (pool.isNotEmpty)
          DslResourceDomainBar(
            entries: pool,
            activeDomain: _domainFilter,
            onSelectDomain: (dom) => setState(() {
              _domainFilter = dom;
              _selectedIds.clear();
            }),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DslManageActionPill(
                label: allSel ? '取消全选' : '全选',
                icon: Icons.select_all_rounded,
                onTap: visible.isEmpty
                    ? null
                    : () => setState(() => allSel
                        ? _selectedIds.removeAll(visible.map((e) => e.id))
                        : _selectedIds.addAll(visible.map((e) => e.id))),
              ),
              DslManageActionPill(
                label: widget.probing ? '测速中...' : (hasSel ? '测速 (${_selectedIds.length})' : '全部测速'),
                icon: Icons.speed_rounded,
                onTap: (!widget.probing && visible.isNotEmpty)
                    ? () => widget.onProbe(hasSel ? visible.where((e) => _selectedIds.contains(e.id)).toList() : visible)
                    : null,
              ),
              DslManageActionPill(
                label: hasSel ? '导出 (${_selectedIds.length})' : '导出',
                icon: Icons.ios_share_rounded,
                onTap: visible.isNotEmpty ? () => _openExport(visible) : null,
              ),
              DslManageActionPill(
                label: hasSel ? '彻底删除 (${_selectedIds.length})' : '彻底删除',
                icon: Icons.delete_outline_rounded,
                danger: true,
                onTap: hasSel ? () => _deleteSelected(visible) : null,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text('当前域暂无外部导入源', style: TextStyle(color: theme.hintColor)))
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  child: GroupedSourceListView(
                    entries: visible,
                    packs: visiblePacks,
                    selectedIds: _selectedIds,
                    onChanged: widget.onChanged,
                    onProbeGroup: widget.probing ? null : widget.onProbe,
                    onToggleSelectGroup: (members, selectAll) => setState(() {
                      final ids = members.map((e) => e.id);
                      if (selectAll) {
                        _selectedIds.addAll(ids);
                      } else {
                        _selectedIds.removeAll(ids);
                      }
                    }),
                    rowBuilder: (list, idx) {
                      final entry = list[idx];
                      return DslManagedSourceRow(
                        entry: entry,
                        index: idx,
                        totalCount: list.length,
                        checked: _selectedIds.contains(entry.id),
                        probeNote: widget.probeNotes[entry.id],
                        cardBg: cardBg,
                        onToggleSelect: () => setState(() {
                          if (!_selectedIds.add(entry.id)) _selectedIds.remove(entry.id);
                        }),
                        onToggleEnabled: (v) async {
                          await DslResourceSourceStore.setEnabled(entry.id, v);
                          await widget.onChanged();
                        },
                        onOpenEdit: () async {
                          final saved = await DslResourceEditDialog.show(context, entry);
                          if (saved != null) await widget.onChanged();
                        },
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
