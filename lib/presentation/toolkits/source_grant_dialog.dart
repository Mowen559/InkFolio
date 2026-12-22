import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/source_grant_models.dart';
import '../../core/toolkits/source_grant_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'source_app_scope_helper.dart';

/// 小程序公共源池三级授权配置弹窗（整域 > 订阅包 packId > 单源 sourceId）
class SourceGrantDialog extends StatefulWidget {
  final ManagedSourceAppTarget app;
  final SourceGrantPolicy initialPolicy;
  final List<ToolkitResourceEntry> allEntries;
  final List<DslResourcePack> allPacks;

  const SourceGrantDialog({
    super.key,
    required this.app,
    required this.initialPolicy,
    required this.allEntries,
    required this.allPacks,
  });

  static Future<bool> show(
    BuildContext context, {
    required ManagedSourceAppTarget app,
    required SourceGrantPolicy initialPolicy,
    required List<ToolkitResourceEntry> allEntries,
    required List<DslResourcePack> allPacks,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => SourceGrantDialog(
        app: app,
        initialPolicy: initialPolicy,
        allEntries: allEntries,
        allPacks: allPacks,
      ),
    );
    return saved == true;
  }

  @override
  State<SourceGrantDialog> createState() => _SourceGrantDialogState();
}

class _SourceGrantDialogState extends State<SourceGrantDialog> {
  late SourceGrantMode _mode;
  late Set<String> _allowedDomains;
  late Set<String> _allowedPackIds;
  late Set<String> _deniedPackIds;
  late Set<String> _allowedSourceIds;
  late Set<String> _deniedSourceIds;

  @override
  void initState() {
    super.initState();
    final p = widget.initialPolicy;
    _mode = p.mode;
    _allowedDomains = Set<String>.from(p.allowedDomains.isNotEmpty ? p.allowedDomains : widget.app.allowedDomains);
    _allowedPackIds = Set<String>.from(p.allowedPackIds);
    _deniedPackIds = Set<String>.from(p.deniedPackIds);
    _allowedSourceIds = Set<String>.from(p.allowedSourceIds);
    _deniedSourceIds = Set<String>.from(p.deniedSourceIds);
  }

  List<ToolkitResourceEntry> get _candidateEntries => widget.allEntries
      .where((e) => !e.isAppContributed && (_allowedDomains.isEmpty || _allowedDomains.contains(e.effectiveDomain)))
      .toList(growable: false);

  SourceGrantPolicy _draftPolicy() => widget.initialPolicy.copyWith(
        mode: _mode,
        allowedDomains: _allowedDomains,
        allowedPackIds: _allowedPackIds,
        deniedPackIds: _deniedPackIds,
        allowedSourceIds: _allowedSourceIds,
        deniedSourceIds: _deniedSourceIds,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final candidates = _candidateEntries;
    final packMap = {for (final p in widget.allPacks) p.id: p};
    final groupedPackIds = <String, List<ToolkitResourceEntry>>{};
    final standalone = <ToolkitResourceEntry>[];
    for (final e in candidates) {
      if (e.packId.isNotEmpty) {
        groupedPackIds.putIfAbsent(e.packId, () => []).add(e);
      } else {
        standalone.add(e);
      }
    }

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('${widget.app.title} · 外部源授权策略', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 480,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<SourceGrantMode>(
              segments: const [
                ButtonSegment(value: SourceGrantMode.deny, label: Text('暂不授权')),
                ButtonSegment(value: SourceGrantMode.allowAll, label: Text('允许整域')),
                ButtonSegment(value: SourceGrantMode.custom, label: Text('按包/源勾选')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 8),
            Text(
              switch (_mode) {
                SourceGrantMode.deny => '安全默认态：此小程序无法访问任何外部公共源池条目。',
                SourceGrantMode.allowAll => '自动授权声明域内的全部启用源（新导入源立即可用）。',
                SourceGrantMode.custom => '按订阅包（packId）或单条源精细控制，整包授权会自动继承后续新增站点。',
              },
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            Expanded(
              child: _mode == SourceGrantMode.deny
                  ? const Center(child: Text('已禁用外部源访问', style: TextStyle(color: Colors.grey)))
                  : ListView(
                      children: [
                        for (final kv in groupedPackIds.entries) ...[
                          ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                            title: Row(
                              children: [
                                Checkbox(
                                  value: _allowedPackIds.contains(kv.key) ||
                                      (_mode == SourceGrantMode.allowAll && !_deniedPackIds.contains(kv.key)),
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _allowedPackIds.add(kv.key);
                                      _deniedPackIds.remove(kv.key);
                                    } else {
                                      _allowedPackIds.remove(kv.key);
                                      _deniedPackIds.add(kv.key);
                                    }
                                  }),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${packMap[kv.key]?.title ?? kv.key}（订阅包）', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                      Text('共 ${kv.value.length} 条 · 展开可精细拉黑单站', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            children: [
                              for (final child in kv.value)
                                CheckboxListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.only(left: 44, right: 16),
                                  value: _draftPolicy().isExternalAllowed(
                                    sourceId: child.id,
                                    domain: child.effectiveDomain,
                                    packId: child.packId,
                                  ),
                                  title: Text(child.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _allowedSourceIds.add(child.id);
                                      _deniedSourceIds.remove(child.id);
                                    } else {
                                      _allowedSourceIds.remove(child.id);
                                      _deniedSourceIds.add(child.id);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ],
                        for (final entry in standalone)
                          CheckboxListTile(
                            dense: true,
                            value: _draftPolicy().isExternalAllowed(
                              sourceId: entry.id,
                              domain: entry.effectiveDomain,
                              packId: entry.packId,
                            ),
                            title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${entry.badgeLabel} · ${entry.effectiveDomain}', style: const TextStyle(fontSize: 11.5)),
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                _allowedSourceIds.add(entry.id);
                                _deniedSourceIds.remove(entry.id);
                              } else {
                                _allowedSourceIds.remove(entry.id);
                                _deniedSourceIds.add(entry.id);
                              }
                            }),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(
          onPressed: () async {
            await SourceGrantStore.saveForApp(_draftPolicy());
            if (context.mounted) Navigator.pop(context, true);
          },
          child: const Text('保存授权'),
        ),
      ],
    );
  }
}
