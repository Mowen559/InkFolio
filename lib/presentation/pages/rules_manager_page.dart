import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../../core/database/app_database.dart';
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
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadRules();
  }

  Future<void> _loadRules() async {
    setState(() => _isLoading = true);
    final rules = await AppDatabase.instance.getAllRules();
    setState(() {
      _rules = rules;
      _isLoading = false;
    });
  }

  void _showImportDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('导入海阔小程序口令'),
          content: TextField(
            controller: controller,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: '请粘贴海阔视界规则口令或 JSON 格式配置...',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () async {
                final text = controller.text.trim();
                if (text.isEmpty) return;
                Navigator.of(ctx).pop();
                await _importRuleFromText(text);
              },
              child: const Text('导入'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _importRuleFromText(String rawText) async {
    try {
      String jsonStr = rawText;
      if (rawText.startsWith('rule://')) {
        jsonStr = utf8.decode(base64Decode(rawText.substring(7)));
      }

      final dynamic data = jsonDecode(jsonStr);
      if (data is Map<String, dynamic>) {
        final rule = HikerRule.fromJson(data);
        await AppDatabase.instance.insertOrUpdateRule(rule);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('✅ 成功导入小程序: ${rule.title}')),
          );
        }
        _loadRules();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('⚠️ 规则导入失败: $e')),
        );
      }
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
    }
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
              ? const Center(child: Text('暂无小程序规则，点击右上角加号导入'))
              : ListView.separated(
                  itemCount: _rules.length,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                  separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
                  itemBuilder: (ctx, index) {
                    final rule = _rules[index];
                    return TvFocusable(
                      onTap: () {},
                      borderRadius: BorderRadius.circular(12),
                      scaleMultiplier: 1.02,
                      child: Card(
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.extension),
                          ),
                          title: Text(rule.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('${rule.author.isNotEmpty ? rule.author : '官方内置'} · v${rule.version}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            onPressed: () => _deleteRule(rule),
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
