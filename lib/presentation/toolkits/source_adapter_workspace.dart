import 'package:flutter/material.dart';
import '../../core/toolkits/file_json_source_adapter.dart';
import '../../core/toolkits/source_pool_share_codec.dart';
import 'dsl_resource_pack_widgets.dart';
import 'source_app_scope_helper.dart';
import 'source_pool_export_dialog.dart';

/// 通用集合型老海阔规则（云深 / 聚阅 / 悦动漫等）原地 JSON 文件治理工作区
class SourceAdapterWorkspace extends StatelessWidget {
  final ManagedSourceAppTarget app;
  final FileJsonSourceStoreAdapter adapter;
  final List<Map<String, dynamic>> items;
  final Map<String, String> probeNotes;
  final bool probing;
  final Future<void> Function(List<({String key, String url})> items) onProbe;
  final Future<void> Function() onChanged;

  const SourceAdapterWorkspace({
    super.key,
    required this.app,
    required this.adapter,
    required this.items,
    required this.probeNotes,
    required this.probing,
    required this.onProbe,
    required this.onChanged,
  });

  Future<void> _importJsonDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final nameKey = adapter.config.fields.nameKey;
    final rawJson = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('导入${app.title}源规则 (口令 / JSON)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: '粘贴 云6oooole/... 短口令、离线口令或规则 JSON（需含 $nameKey 字段）',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('导入')),
        ],
      ),
    );
    ctrl.dispose();
    if (rawJson == null || rawJson.isEmpty) return;
    try {
      if (SourcePoolShareCodec.looksLikeSourceShareText(rawJson) ||
          RegExp(r'云[0-9]+[o0]+le\/|pasteme|cmd\.im|netcut\.cn|textdb\.online', caseSensitive: false).hasMatch(rawJson)) {
        final res = await SourcePoolShareCodec.importFromText(rawJson, adapterOverride: adapter);
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(res.message)));
        }
        if (res.ok) await onChanged();
        return;
      }
      await adapter.importRawJson(rawJson);
      await onChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('导入 JSON 失败: $e')));
      }
    }
  }

  Future<void> _exportAdapterSources(BuildContext context) async {
    if (items.isEmpty) return;
    final payload = SourcePoolShareCodec.encodeAdapterSourcesJson(
      appId: app.id,
      title: app.title,
      items: items,
    );
    await SourcePoolExportDialog.show(
      context,
      title: app.title,
      itemCount: items.length,
      jsonPayload: payload,
      suggestedFileName: '${app.id}_sources_${DateTime.now().millisecondsSinceEpoch}.json',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = adapter.config;
    final cardBg = theme.brightness == Brightness.dark
        ? const Color(0xFF21242D)
        : theme.colorScheme.surfaceContainerLow;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${app.title} · ${cfg.subtitle}管理', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Text(
                  cfg.description.isNotEmpty
                      ? '${cfg.description}（共 ${items.length} 条）'
                      : '直连读写 ${cfg.filePath}（共 ${items.length} 条）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ]),
            ),
            OutlinedButton.icon(
              key: ValueKey('adapter_export_btn_${app.id}'),
              icon: const Icon(Icons.ios_share_rounded, size: 17),
              label: const Text('导出'),
              onPressed: items.isEmpty ? null : () => _exportAdapterSources(context),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: ValueKey('adapter_import_json_btn_${app.id}'),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('导入 JSON'),
              onPressed: () => _importJsonDialog(context),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer.withOpacity(0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text('此规则使用私有本地文件原地管理，不参与公共源池跨应用授权。', style: TextStyle(fontSize: 11.5)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            DslManageActionPill(
              label: '全部启用',
              icon: Icons.check_circle_outline_rounded,
              onTap: items.isEmpty ? null : () async { await adapter.batchToggle(true); await onChanged(); },
            ),
            DslManageActionPill(
              label: '全部禁用',
              icon: Icons.pause_circle_outline_rounded,
              onTap: items.isEmpty ? null : () async { await adapter.batchToggle(false); await onChanged(); },
            ),
            DslManageActionPill(
              label: probing ? '测速中...' : '全部测速',
              icon: Icons.speed_rounded,
              onTap: (!probing && items.isNotEmpty)
                  ? () => onProbe([for (final r in items) (key: 'ad_${app.id}_${cfg.fields.identityOf(r)}', url: cfg.fields.urlOf(r))])
                  : null,
            ),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: items.isEmpty
              ? Center(child: Text('暂无${app.title}规则，可点击右上角「导入 JSON」添加', style: TextStyle(color: theme.hintColor)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final r = items[idx];
                    final idKey = cfg.fields.identityOf(r);
                    final enabled = cfg.fields.isEnabled(r);
                    final url = cfg.fields.urlOf(r);
                    final group = cfg.fields.groupOf(r);
                    final note = probeNotes['ad_${app.id}_$idKey'];
                    return Card(
                      elevation: 0,
                      color: cardBg,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: ListTile(
                        leading: Switch(
                          value: enabled,
                          onChanged: (v) async { await adapter.toggleItem(idKey, v); await onChanged(); },
                        ),
                        title: Text(cfg.fields.nameOf(r), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          [if (group.isNotEmpty) group, if (url.isNotEmpty) url else '本地/自定义源', enabled ? '已启用' : '已禁用', if (note != null) note].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: theme.hintColor),
                        ),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: '置顶',
                            icon: const Icon(Icons.vertical_align_top_rounded, size: 18),
                            onPressed: idx == 0 ? null : () async { await adapter.pinItem(idKey); await onChanged(); },
                          ),
                          IconButton(
                            tooltip: '删除',
                            icon: Icon(Icons.delete_outline_rounded, size: 18, color: Colors.red.shade400),
                            onPressed: () async { await adapter.deleteItem(idKey); await onChanged(); },
                          ),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
