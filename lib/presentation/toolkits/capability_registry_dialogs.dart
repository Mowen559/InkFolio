import 'package:flutter/material.dart';
import '../../core/dsl/dsl_role_dispatcher.dart';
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
                            return CheckboxListTile(
                              dense: true,
                              value: checked,
                              title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                '${(r.group ?? '').trim().isEmpty ? "默认" : r.group} · ${r.isDeepApp ? "DSL 组件包" : "规则"}',
                                style: const TextStyle(fontSize: 11.5),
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

/// 动态编辑能力底座对外提供的角色（支持标准角色多选 + 自定义角色补充）
Future<List<String>?> showEditCapabilityRolesDialog(
  BuildContext context,
  CapabilityBaseSnapshot snap,
) async {
  final selected = snap.roles.toSet();
  final customCtrl = TextEditingController();
  final extraRoles = snap.roles.where((r) => !DslRoleDispatcher.knownRoleNames.containsKey(r)).toList();
  final res = await showDialog<List<String>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final allKeys = {...DslRoleDispatcher.knownRoleNames.keys, ...extraRoles}.toList();
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('编辑「${snap.title}」提供能力', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 420,
            height: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: customCtrl,
                        decoration: const InputDecoration(
                          hintText: '补充自定义角色标识 (如 ocr-provider)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () {
                        final raw = customCtrl.text.trim();
                        if (raw.isEmpty) return;
                        setState(() {
                          selected.add(raw);
                          if (!extraRoles.contains(raw)) extraRoles.add(raw);
                          customCtrl.clear();
                        });
                      },
                      child: const Text('添加'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: allKeys.length,
                    itemBuilder: (_, idx) {
                      final role = allKeys[idx];
                      final label = DslRoleDispatcher.roleDisplayName(role);
                      return CheckboxListTile(
                        dense: true,
                        value: selected.contains(role),
                        title: Text(label == role ? role : '$label ($role)', style: const TextStyle(fontSize: 12.5)),
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              selected.add(role);
                            } else {
                              selected.remove(role);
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
              onPressed: () => Navigator.of(ctx).pop(selected.toList()),
              child: const Text('保存能力配置'),
            ),
          ],
        );
      },
    ),
  );
  customCtrl.dispose();
  return res;
}
