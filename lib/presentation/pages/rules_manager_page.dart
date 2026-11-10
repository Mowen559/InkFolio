import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../../core/database/app_database.dart';
import '../../core/market/rule_import_service.dart';
import '../components/tv_focusable_card.dart';
import 'market_page.dart';

/// 小程序规则管理与海阔口令导入导出 (TV 遥控器与触控双向支持)
class RulesManagerPage extends StatefulWidget {
  const RulesManagerPage({super.key});

  @override
  State<RulesManagerPage> createState() => _RulesManagerPageState();
}

class _RulesManagerPageState extends State<RulesManagerPage> {
  List<HikerRule> _rules = [];
  String? _activeRuleId;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadRules();
    RuleImportService.changeNotifier.addListener(_onRulesChanged);
  }

  @override
  void dispose() {
    RuleImportService.changeNotifier.removeListener(_onRulesChanged);
    super.dispose();
  }

  void _onRulesChanged() {
    if (mounted) _loadRules();
  }

  Future<void> _loadRules() async {
    setState(() => _isLoading = true);
    final rules = await AppDatabase.instance.getAllRules();
    final activeId = await AppDatabase.instance.getActiveRuleId();
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _activeRuleId = activeId ?? (rules.isNotEmpty ? rules.first.id : null);
      _isLoading = false;
    });
  }

  void _showImportDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.add_link_rounded, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 12),
              const Text('导入小程序口令', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '粘贴海阔云口令 (云60000le...)、￥口令、base64:// 或 JSON 规则...',
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    if (data?.text != null && data!.text!.isNotEmpty) {
                      controller.text = data.text!;
                    }
                  },
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('粘贴剪贴板'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final text = controller.text.trim();
                if (text.isEmpty) return;
                Navigator.of(ctx).pop();
                await _importRuleFromText(text);
              },
              child: const Text('确认导入'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _importRuleFromText(String rawText) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            SizedBox(width: 12),
            Text('正在解析并下载口令规则，请稍候...'),
          ],
        ),
        duration: Duration(seconds: 15),
      ),
    );

    try {
      final result = await RuleImportService.instance.parseAndImport(rawText);
      messenger.hideCurrentSnackBar();
      if (!mounted) return;

      if (result.success) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text('✅ ' + result.message),
          ),
        );
        _loadRules();
        RuleImportService.changeNotifier.notifyRuleChanged();
      } else {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text('⚠️ ' + result.message),
          ),
        );
      }
    } catch (e) {
      messenger.hideCurrentSnackBar();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text('⚠️ 规则导入失败: $e'),
        ),
      );
    }
  }

  Future<void> _deleteRule(HikerRule rule) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除小程序「${rule.title}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await AppDatabase.instance.deleteRule(rule.id);
      _loadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
    }
  }

  Future<void> _selectAndApplyRule(HikerRule rule) async {
    await AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _activeRuleId = rule.id;
    });
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        content: Text('已成功切换为小程序「${rule.title}」'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('小程序与规则管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.storefront_outlined),
            tooltip: '生态市场',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MarketPage()),
              );
              _loadRules();
              RuleImportService.changeNotifier.notifyRuleChanged();
            },
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '导入规则口令',
            onPressed: _showImportDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _rules.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 80,
                          height: 80,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                          ),
                          child: Icon(Icons.layers_clear_outlined, size: 40, color: Theme.of(context).colorScheme.primary),
                        ),
                        const SizedBox(height: 16),
                        const Text('暂无小程序规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Text('您可以从生态市场一键安装，或导入海阔规则口令', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: _showImportDialog,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('导入口令'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: _rules.length,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  separatorBuilder: (ctx, idx) => const SizedBox(height: 10),
                  itemBuilder: (ctx, index) {
                    final rule = _rules[index];
                    final isActive = rule.id == _activeRuleId;
                    return TvFocusable(
                      onTap: () => _selectAndApplyRule(rule),
                      borderRadius: BorderRadius.circular(16),
                      scaleMultiplier: 1.02,
                      child: Card(
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: isActive
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).dividerColor.withOpacity(0.08),
                            width: isActive ? 1.5 : 0.8,
                          ),
                        ),
                        color: isActive
                            ? Theme.of(context).colorScheme.primary.withOpacity(0.06)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context).colorScheme.primary.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.extension_rounded,
                                  color: isActive ? Colors.white : Theme.of(context).colorScheme.primary,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            rule.title,
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                              color: isActive
                                                  ? Theme.of(context).colorScheme.primary
                                                  : null,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (isActive) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Theme.of(context).colorScheme.primary,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: const Text(
                                              '使用中',
                                              style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context).colorScheme.surfaceVariant,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            rule.author.isNotEmpty ? rule.author : '官方内置',
                                            style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text('v${rule.version}', style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.copy_rounded, size: 18),
                                tooltip: '复制规则口令',
                                onPressed: () {
                                  final raw = jsonEncode(rule.toMap());
                                  final b64 = 'rule://${base64Encode(utf8.encode(raw))}';
                                  Clipboard.setData(ClipboardData(text: b64));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('已复制口令: ${rule.title}')),
                                  );
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                                tooltip: '删除规则',
                                onPressed: () => _deleteRule(rule),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
