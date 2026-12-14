import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/market_service.dart';
import '../../../domain/models/rule_source.dart';

/// 规则仓库管理子页面（无预设或示例地址，仅管理用户自主填写的仓库源）
class RuleSourcesSubpage extends StatefulWidget {
  final List<RuleSource>? initialSources;

  const RuleSourcesSubpage({super.key, this.initialSources});

  @override
  State<RuleSourcesSubpage> createState() => _RuleSourcesSubpageState();
}

class _RuleSourcesSubpageState extends State<RuleSourcesSubpage> {
  List<RuleSource> _sources = [];
  bool _isLoading = true;
  String? _testingId;

  @override
  void initState() {
    super.initState();
    if (widget.initialSources != null) {
      _sources = List.of(widget.initialSources!);
      _isLoading = false;
    } else {
      _loadSources();
    }
  }

  Future<void> _loadSources() async {
    setState(() => _isLoading = true);
    try {
      final list = await AppDatabase.instance.getRuleSources();
      final active = list.where((s) => s.isActive).toList();
      final single = list.isEmpty ? <RuleSource>[] : [active.isNotEmpty ? active.first : list.first];
      if (mounted) {
        setState(() {
          _sources = single;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[RuleSourcesSubpage] _loadSources failed: $e');
      if (mounted) {
        setState(() {
          _sources = [];
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _setActive(RuleSource source) async {
    await AppDatabase.instance.setActiveRuleSource(source.id);
    await MarketService.instance.setSubscriptionUrl(source.url);
    await _loadSources();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已启用规则仓库「${source.name}」'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _deleteSource(RuleSource source) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除规则仓库'),
        content: Text('确定删除规则仓库「${source.name}」？删除后将不再从该源拉取规则。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    await AppDatabase.instance.deleteRuleSource(source.id);
    if (source.isActive) {
      await MarketService.instance.setSubscriptionUrl(null);
    }
    await _loadSources();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已删除「${source.name}」')),
      );
    }
  }

  Future<void> _testSource(RuleSource source) async {
    setState(() => _testingId = source.id);
    try {
      final rules = await MarketService.instance.fetchMarketRules(
        forceRefresh: true,
        subscriptionUrl: source.url,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              rules.isEmpty
                  ? '已连接「${source.name}」，但未解析出规则条目'
                  : '连接成功，共检测到 ${rules.length} 条规则',
            ),
            backgroundColor: rules.isEmpty ? Colors.orange : Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('连接测试失败: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _testingId = null);
    }
  }

  Future<void> _showAddOrEditDialog([RuleSource? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? '添加规则仓库' : '更换订阅链接'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '仓库名称',
                      hintText: '输入仓库名称',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: '仓库索引地址',
                      hintText: 'https://...',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        tooltip: '粘贴地址',
                        onPressed: () async {
                          final data = await Clipboard.getData('text/plain');
                          final pasted = data?.text?.trim() ?? '';
                          if (pasted.isNotEmpty) {
                            urlCtrl.text = pasted;
                            setDialogState(() {});
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: '备注说明（选填）',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final url = urlCtrl.text.trim();
                if (name.isEmpty || url.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('请填写完整的仓库名称与索引地址')),
                  );
                  return;
                }

                final allStored = await AppDatabase.instance.getRuleSources();
                final newSource = RuleSource(
                  id: existing?.id ?? 'src_${DateTime.now().millisecondsSinceEpoch}',
                  name: name,
                  url: url,
                  description: descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
                  isActive: true,
                  createdAt: existing?.createdAt ?? DateTime.now().millisecondsSinceEpoch,
                );

                // 严格保障单订阅仓库：清理多余历史项并确保唯一仓库处于启用态
                for (final item in allStored) {
                  if (item.id != newSource.id) {
                    await AppDatabase.instance.deleteRuleSource(item.id);
                  }
                }
                if (existing == null || !allStored.any((item) => item.id == newSource.id)) {
                  await AppDatabase.instance.addRuleSource(newSource);
                } else {
                  await AppDatabase.instance.updateRuleSource(newSource);
                }
                await AppDatabase.instance.setActiveRuleSource(newSource.id);
                await MarketService.instance.setSubscriptionUrl(url);

                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  if (widget.initialSources != null) {
                    setState(() => _sources = [newSource]);
                  } else {
                    await _loadSources();
                  }
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSource = _sources.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('规则仓库管理'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: hasSource
                ? FilledButton.tonalIcon(
                    key: const ValueKey('rule_source_replace_btn'),
                    icon: const Icon(Icons.edit_rounded, size: 17),
                    label: const Text('更换订阅链接'),
                    onPressed: () => _showAddOrEditDialog(_sources.first),
                  )
                : FilledButton.tonalIcon(
                    key: const ValueKey('rule_source_add_btn'),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加'),
                    onPressed: () => _showAddOrEditDialog(),
                  ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _sources.isEmpty
              ? _buildEmptyState(theme)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  itemCount: _sources.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (ctx, index) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: _buildSourceCard(theme, _sources[index]),
                    ),
                  ),
                ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 28),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: theme.dividerColor.withOpacity(0.18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withOpacity(0.55),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.source_rounded,
                    size: 32,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  '暂无规则仓库',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  '添加您填写的规则仓库索引地址后，规则市场将仅从当前启用的仓库拉取列表；未添加时保持为空。',
                  style: TextStyle(fontSize: 13, height: 1.5, color: theme.hintColor),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('添加规则仓库'),
                  onPressed: () => _showAddOrEditDialog(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSourceCard(ThemeData theme, RuleSource source) {
    final isTesting = _testingId == source.id;
    final activeColor = Colors.green.shade600;

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: source.isActive
              ? theme.colorScheme.primary.withOpacity(0.75)
              : theme.dividerColor.withOpacity(0.22),
          width: source.isActive ? 1.5 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(
                        source.name,
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                      ),
                      if (source.isActive)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: activeColor.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_rounded, size: 13, color: activeColor),
                              const SizedBox(width: 4),
                              Text(
                                '使用中',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: activeColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz_rounded, size: 20),
                  onSelected: (action) {
                    if (action == 'edit') {
                      _showAddOrEditDialog(source);
                    } else if (action == 'delete') {
                      _deleteSource(source);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑')),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('删除', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.dividerColor.withOpacity(0.16)),
              ),
              child: Text(
                source.url,
                style: TextStyle(
                  fontSize: 12,
                  color: theme.hintColor,
                  fontFamily: 'monospace',
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (source.description != null && source.description!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                source.description!,
                style: TextStyle(fontSize: 12.5, color: theme.hintColor),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  icon: isTesting
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering_rounded, size: 14),
                  label: const Text('测试连接'),
                  onPressed: isTesting ? null : () => _testSource(source),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  icon: const Icon(Icons.edit_rounded, size: 14),
                  label: const Text('更换链接'),
                  onPressed: () => _showAddOrEditDialog(source),
                ),
                if (!source.isActive) ...[
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 14),
                    label: const Text('启用'),
                    onPressed: () => _setActive(source),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
