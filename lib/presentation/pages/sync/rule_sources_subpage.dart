import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/market_service.dart';
import '../../../domain/models/rule_source.dart';

/// 规则资源仓库管理子页面 (多源管理与 SQLite 数据库持久化)
/// 严格恪守技术中立与去中心化原则，默认零内置任何外部源。
class RuleSourcesSubpage extends StatefulWidget {
  const RuleSourcesSubpage({super.key});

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
    _loadSources();
  }

  Future<void> _loadSources() async {
    setState(() => _isLoading = true);
    try {
      final list = await AppDatabase.instance.getRuleSources();
      if (mounted) {
        setState(() {
          _sources = list;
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
        SnackBar(content: Text('已切换并激活规则仓库: 《${source.name}》'), backgroundColor: Colors.green),
      );
    }
  }

  Future<void> _deleteSource(RuleSource source) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除规则仓库'),
        content: Text('确定要删除规则仓库《${source.name}》吗？删除后将不再从该源同步。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await AppDatabase.instance.deleteRuleSource(source.id);
      if (source.isActive) {
        await MarketService.instance.setSubscriptionUrl(null);
      }
      await _loadSources();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已删除规则仓库《${source.name}》')),
        );
      }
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
            content: Text('连接成功！从《${source.name}》检测到 ${rules.length} 条可用规则'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('连接测试失败: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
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
    bool isActive = existing?.isActive ?? (_sources.isEmpty);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? '添加规则仓库' : '编辑规则仓库'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('💡 第三方开源仓库示例直链：', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const Expanded(
                            child: SelectableText(
                              'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
                              style: TextStyle(fontSize: 10, color: Colors.blueAccent),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.copy, size: 14),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            tooltip: '复制示例直链',
                            onPressed: () {
                              Clipboard.setData(const ClipboardData(text: 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json'));
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制示例直链')));
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '免责声明：本客户端为中立沙箱执行器，不对第三方仓库提供的任何规则与内容承担责任。',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '仓库名称',
                    hintText: '例如：第三方规则库 (cloudcat223)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: '仓库直链 / rules-index.json 地址',
                    hintText: 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.paste_rounded, size: 18),
                      tooltip: '从剪贴板粘贴',
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text != null && data!.text!.trim().isNotEmpty) {
                          urlCtrl.text = data.text!.trim();
                          setDialogState(() {});
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '💡 示例: https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: '描述说明 (选填)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('设为当前激活使用的仓库', style: TextStyle(fontSize: 13)),
                  value: isActive,
                  onChanged: (val) => setDialogState(() => isActive = val ?? false),
                ),
              ],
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
                    const SnackBar(content: Text('请填写完整的仓库名称和 URL')),
                  );
                  return;
                }

                final newSource = RuleSource(
                  id: existing?.id ?? 'src_${DateTime.now().millisecondsSinceEpoch}',
                  name: name,
                  url: url,
                  description: descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
                  isActive: isActive,
                  createdAt: existing?.createdAt ?? DateTime.now().millisecondsSinceEpoch,
                );

                if (existing == null) {
                  await AppDatabase.instance.addRuleSource(newSource);
                } else {
                  await AppDatabase.instance.updateRuleSource(newSource);
                }

                if (isActive) {
                  await MarketService.instance.setSubscriptionUrl(url);
                }

                if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
                if (mounted) {
                  await _loadSources();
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('规则资源仓库管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: '添加规则仓库',
            onPressed: () => _showAddOrEditDialog(),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 中立白盒声明横幅
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: theme.colorScheme.primary.withOpacity(0.2)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.shield_outlined, color: theme.colorScheme.primary, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '技术中立原则：DeepCloud 不内置任何网络规则。所有规则仓库均由您完全自主添加、切换和管理，数据严格持久化在本地 SQLite 数据库中。',
                                style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      if (_sources.isEmpty)
                        _buildEmptyState(theme)
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _sources.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 12),
                          itemBuilder: (ctx, index) => _buildSourceCard(theme, _sources[index]),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(64),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor.withAlpha(50)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.alt_route_rounded, size: 48, color: theme.hintColor),
          const SizedBox(height: 14),
          const Text(
            '尚未添加任何规则仓库',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            '当前为纯净白盒中立沙箱状态。点击下方按钮添加您的第一个规则仓库。',
            style: TextStyle(fontSize: 12, color: theme.hintColor),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加规则仓库'),
            onPressed: () => _showAddOrEditDialog(),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.dividerColor.withAlpha(60)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.help_outline_rounded, size: 14, color: Colors.blueAccent),
                    SizedBox(width: 6),
                    Text('第三方规则仓库配置示例：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('• 仓库名称：第三方开源规则库', style: TextStyle(fontSize: 11)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    const Expanded(
                      child: SelectableText(
                        'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
                        style: TextStyle(fontSize: 11, color: Colors.blueAccent),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 15),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: '复制示例直链',
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json'));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制第三方示例直链')));
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  '（软件保持绝对白盒中立，不内置任何规则。您需自行承担使用第三方规则带来的内容与法律风险）',
                  style: TextStyle(fontSize: 10, color: Colors.grey),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceCard(ThemeData theme, RuleSource source) {
    final isTesting = _testingId == source.id;

    return Card(
      elevation: source.isActive ? 2 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: source.isActive
              ? theme.colorScheme.primary
              : theme.dividerColor.withOpacity(0.25),
          width: source.isActive ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        source.name,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      if (source.isActive) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_rounded, size: 12, color: Colors.green),
                              SizedBox(width: 4),
                              Text(
                                '使用中',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.green,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  onSelected: (action) {
                    if (action == 'edit') {
                      _showAddOrEditDialog(source);
                    } else if (action == 'delete') {
                      _deleteSource(source);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('删除', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              source.url,
              style: TextStyle(
                fontSize: 12,
                color: theme.hintColor,
                fontFamily: 'monospace',
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (source.description != null && source.description!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                source.description!,
                style: TextStyle(fontSize: 12, color: theme.hintColor),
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
                if (!source.isActive)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 14),
                    label: const Text('设为当前源'),
                    onPressed: () => _setActive(source),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
