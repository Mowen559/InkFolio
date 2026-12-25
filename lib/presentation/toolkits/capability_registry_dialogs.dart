import 'package:flutter/material.dart';
import '../../core/dsl/dsl_role_dispatcher.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/hiker_adapter.dart';
import '../../core/market/market_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';
import '../pages/market/market_capability_tags.dart';

/// 选择本地已安装的小程序/规则动态纳管为能力底座
Future<List<HikerRule>?> showPickLocalRulesForCapabilityDialog(
  BuildContext context,
  List<HikerRule> miniAppRules,
) async {
  final selectedIds = <String>{};
  var keyword = '';
  return showDialog<List<HikerRule>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final filtered = miniAppRules.where((r) {
          if (keyword.isEmpty) return true;
          final hay = '${r.title} ${r.author} ${r.group ?? ''}'.toLowerCase();
          return hay.contains(keyword.toLowerCase());
        }).toList();
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('纳管本地规则为能力底座', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 440,
            height: 360,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    hintText: '搜索现有规则或工具...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => keyword = v.trim()),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(child: Text('暂无可纳管的本地规则'))
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (_, idx) {
                            final r = filtered[idx];
                            final checked = selectedIds.contains(r.id);
                            final reg = ContributionRegistry.instance;
                            final bundle = r.isDeepApp
                                ? null
                                : (reg.bundleFor(HikerAdapter.providerIdForRule(r.id)) ??
                                    HikerAdapter.projectRule(r));
                            final roles = bundle?.providers.map((p) => p.role).toSet().toList() ?? const <String>[];
                            return CheckboxListTile(
                              dense: true,
                              value: checked,
                              title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${(r.group ?? '').trim().isEmpty ? "默认" : r.group} · ${r.isDeepApp ? "DSL 组件包" : "扩展规则"}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  if (roles.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    MarketCapabilityTags(roles: roles, maxTags: 4),
                                  ],
                                ],
                              ),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    selectedIds.add(r.id);
                                  } else {
                                    selectedIds.remove(r.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
            FilledButton(
              onPressed: selectedIds.isEmpty
                  ? null
                  : () {
                      final chosen = miniAppRules.where((r) => selectedIds.contains(r.id)).toList();
                      Navigator.of(ctx).pop(chosen);
                    },
              child: Text('移入底座 (${selectedIds.length})'),
            ),
          ],
        );
      },
    ),
  );
}

/// 从已订阅规则仓库筛选能力底座/工具规则并一键安装注册
Future<MarketRuleItem?> showPickMarketCapabilityDialog(
  BuildContext context, {
  required Set<String> registeredKeys,
}) async {
  var keyword = '';
  List<MarketRuleItem>? items;
  String? error;
  var loading = true;

  return showDialog<MarketRuleItem>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        if (loading && items == null && error == null) {
          MarketService.instance.fetchMarketRules().then((res) {
            if (!ctx.mounted) return;
            final sorted = List<MarketRuleItem>.from(res)
              ..sort((a, b) {
                final aScore = (a.isCapabilityBase ? 0 : (a.roles.isNotEmpty ? 1 : 2));
                final bScore = (b.isCapabilityBase ? 0 : (b.roles.isNotEmpty ? 1 : 2));
                final diff = aScore.compareTo(bScore);
                return diff != 0 ? diff : a.sortOrder.compareTo(b.sortOrder);
              });
            setState(() {
              items = sorted;
              loading = false;
            });
          }).catchError((e) {
            if (!ctx.mounted) return;
            setState(() {
              error = '$e';
              loading = false;
            });
          });
        }

        final list = (items ?? const <MarketRuleItem>[]).where((it) {
          if (keyword.isEmpty) return true;
          final hay = '${it.title} ${it.description} ${it.roles.join(' ')} ${it.category}'.toLowerCase();
          return hay.contains(keyword.toLowerCase());
        }).toList();

        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('从仓库动态注册能力底座', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 460,
            height: 380,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    hintText: '搜索能力名称、角色或分类...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => keyword = v.trim()),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : error != null
                          ? Center(child: Text('读取仓库失败：$error'))
                          : list.isEmpty
                              ? const Center(child: Text('暂未获取到规则仓库内容，请先配置订阅源'))
                              : ListView.separated(
                                  itemCount: list.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (_, idx) {
                                    final it = list[idx];
                                    final key = CapabilityBaseRegistry.normalizeKey(it.id);
                                    final already = registeredKeys.contains(key);
                                    return ListTile(
                                      dense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                      title: Row(
                                        children: [
                                          Expanded(child: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                          if (already)
                                            const Text('已注册', style: TextStyle(fontSize: 11, color: Colors.green)),
                                        ],
                                      ),
                                      subtitle: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(it.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                                          if (it.roles.isNotEmpty || it.isCapabilityBase) ...[
                                            const SizedBox(height: 4),
                                            MarketCapabilityTags(roles: it.roles, isCapabilityBase: it.isCapabilityBase),
                                          ],
                                        ],
                                      ),
                                      trailing: FilledButton.tonal(
                                        onPressed: () => Navigator.of(ctx).pop(it),
                                        child: Text(already ? '重装更新' : '注册'),
                                      ),
                                    );
                                  },
                                ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
          ],
        );
      },
    ),
  );
}

/// 管理能力底座已识别 / DSL 声明的能力角色（不内置无关预设，支持停用或补充自定义标识）
Future<List<String>?> showEditCapabilityRolesDialog(
  BuildContext context,
  CapabilityBaseSnapshot snap,
) =>
    showDialog<List<String>>(
      context: context,
      builder: (_) => _EditCapabilityRolesDialog(snap: snap),
    );

class _EditCapabilityRolesDialog extends StatefulWidget {
  final CapabilityBaseSnapshot snap;
  const _EditCapabilityRolesDialog({required this.snap});

  @override
  State<_EditCapabilityRolesDialog> createState() => _EditCapabilityRolesDialogState();
}

class _EditCapabilityRolesDialogState extends State<_EditCapabilityRolesDialog> {
  late final Set<String> _selected = widget.snap.roles.toSet();
  late final List<String> _candidates = <String>[...widget.snap.roles];
  final TextEditingController _customCtrl = TextEditingController();
  bool _showPresets = false;

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pipelines = widget.snap.exportedPipelines;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('「${widget.snap.title}」已识别能力', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 420,
        height: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customCtrl,
                    decoration: const InputDecoration(
                      hintText: '补充自定义能力标识 (可选)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () {
                    final raw = _customCtrl.text.trim();
                    if (raw.isEmpty) return;
                    setState(() {
                      _selected.add(raw);
                      if (!_candidates.contains(raw)) _candidates.add(raw);
                      _customCtrl.clear();
                    });
                  },
                  child: const Text('添加'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  if (_candidates.isEmpty && pipelines.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '未从规则声明中自动识别到能力角色，可直接点选下方标准角色或输入自定义标识：',
                        style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                      ),
                    ),
                  for (final role in _candidates)
                    CheckboxListTile(
                      dense: true,
                      value: _selected.contains(role),
                      title: Text(
                        DslRoleDispatcher.roleDisplayName(role) == role
                            ? role
                            : '${DslRoleDispatcher.roleDisplayName(role)} ($role)',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selected.add(role);
                          } else {
                            _selected.remove(role);
                          }
                        });
                      },
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('cap_toggle_standard_roles_btn'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      ),
                      icon: Icon(_showPresets ? Icons.expand_less : Icons.expand_more, size: 16),
                      label: Text(_showPresets ? '收起标准角色' : '选择标准角色', style: const TextStyle(fontSize: 11.5)),
                      onPressed: () => setState(() => _showPresets = !_showPresets),
                    ),
                  ),
                  if (_showPresets)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final entry in DslRoleDispatcher.knownRoleNames.entries)
                          FilterChip(
                            label: Text(entry.value, style: const TextStyle(fontSize: 11)),
                            selected: _selected.contains(entry.key),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onSelected: (v) {
                              setState(() {
                                if (v) {
                                  _selected.add(entry.key);
                                  if (!_candidates.contains(entry.key)) _candidates.add(entry.key);
                                } else {
                                  _selected.remove(entry.key);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                  if (pipelines.isNotEmpty) ...[
                    const Divider(height: 16),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        'DSL 导出接口 (${pipelines.length})',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: theme.hintColor),
                      ),
                    ),
                    for (final p in pipelines)
                      ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        leading: const Icon(Icons.api_rounded, size: 16),
                        title: Text(p.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        subtitle: p.description.isNotEmpty
                            ? Text(p.description, style: const TextStyle(fontSize: 11))
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('保存能力配置'),
        ),
      ],
    );
  }
}

/// 底座卡片底部单行紧凑操作按钮（从 CapabilityRegistrySidebarPane 拆出以保持单文件精简）
Widget buildCapabilityCardActionButton(
  String label,
  VoidCallback onPressed, {
  bool filled = false,
  Color? foreground,
}) {
  const pad = EdgeInsets.symmetric(horizontal: 10, vertical: 6);
  final child = Text(label, maxLines: 1, style: const TextStyle(fontSize: 11));
  final common = ButtonStyle(
    visualDensity: VisualDensity.compact,
    minimumSize: const WidgetStatePropertyAll(Size.zero),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const WidgetStatePropertyAll(pad),
    foregroundColor: foreground != null ? WidgetStatePropertyAll(foreground) : null,
  );
  return filled
      ? FilledButton.tonal(style: common, onPressed: onPressed, child: child)
      : OutlinedButton(style: common, onPressed: onPressed, child: child);
}
