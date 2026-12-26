import 'package:flutter/material.dart';
import '../../core/player/m3u8_cleaner_service.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/hls_ad_rule_source_bridge.dart';

/// 源管理「去广告增强规则插件」新建与批量 JSON 导入弹窗（严格零内置三方规则）
class AdRuleImportDialog {
  AdRuleImportDialog._();

  static Future<int> show(BuildContext context) async {
    final saved = await showDialog<int>(
      context: context,
      builder: (_) => const _AdRuleImportBody(),
    );
    return saved ?? 0;
  }
}

class _AdRuleImportBody extends StatefulWidget {
  const _AdRuleImportBody();

  @override
  State<_AdRuleImportBody> createState() => _AdRuleImportBodyState();
}

class _AdRuleImportBodyState extends State<_AdRuleImportBody> {
  int _tab = 0; // 0: 单条新建, 1: JSON 批量导入
  bool _saving = false;
  String? _error;

  final _nameCtrl = TextEditingController();
  final _hostsCtrl = TextEditingController();
  final _regexCtrl = TextEditingController();
  final _groupCtrl = TextEditingController(text: HlsAdRuleSourceBridge.defaultGroup);
  final _jsonCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostsCtrl.dispose();
    _regexCtrl.dispose();
    _groupCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final group = _groupCtrl.text.trim().isNotEmpty
          ? _groupCtrl.text.trim()
          : HlsAdRuleSourceBridge.defaultGroup;
      final List<M3u8ClearAdRule> rules;
      if (_tab == 0) {
        final regexLines = _regexCtrl.text
            .split(RegExp(r'[\r\n]+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (regexLines.isEmpty) {
          setState(() {
            _error = '请至少填写一条正则或广告块时长前缀';
            _saving = false;
          });
          return;
        }
        final hosts = _hostsCtrl.text
            .split(RegExp(r'[,;\s]+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        rules = [
          M3u8ClearAdRule(name: _nameCtrl.text.trim(), hosts: hosts, regex: regexLines),
        ];
      } else {
        rules = HlsAdRuleSourceBridge.parseRulesJson(_jsonCtrl.text);
        if (rules.isEmpty) {
          setState(() {
            _error = '未解析到有效规则（每条规则至少需包含非空 regex 字段）';
            _saving = false;
          });
          return;
        }
      }
      final entries = rules
          .map((r) => HlsAdRuleSourceBridge.toResourceEntry(r, group: group))
          .toList(growable: false);
      final count = await DslResourceSourceStore.upsertAll(entries);
      await HlsAdRuleSourceBridge.syncFromStore();
      if (mounted) Navigator.of(context).pop(count);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '解析失败：$e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('新增 / 导入去广告规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('单条新建')),
                  ButtonSegment(value: 1, label: Text('JSON 批量导入')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() {
                  _tab = s.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _groupCtrl,
                decoration: const InputDecoration(
                  labelText: '所属分组 / 规则包名称',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (_tab == 0) ...[
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '规则名称',
                    hintText: '留空则按域名自动命名',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _hostsCtrl,
                  decoration: const InputDecoration(
                    labelText: '匹配域名（可选，逗号分隔）',
                    hintText: '留空表示对所有站点生效',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _regexCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '切片正则或块时长前缀（每行一条）',
                    hintText: '例如：\n15.5\n/promo_\\w+\\.ts',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _jsonCtrl,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    labelText: '粘贴 M3u8ClearAdRule 兼容 JSON',
                    hintText: '支持单个对象、数组或 {"rules": [{"name": "...", "hosts": [], "regex": ["..."]}]}',
                    isDense: true,
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(fontSize: 12, color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(0), child: const Text('取消')),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? '保存中...' : '保存并启用'),
        ),
      ],
    );
  }
}
