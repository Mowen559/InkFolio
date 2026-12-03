import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../domain/models/col_type.dart';
import '../../../../domain/models/rule.dart';

/// 面向一定基础用户与小窗调试的轻量直观微调抽屉
class HikerDraftInlineTuneSheet extends StatefulWidget {
  final HikerRule draftRule;
  final HikerDraftEntry currentEntry;
  final String currentKeyword;
  final String? currentTargetUrl;
  final void Function(
    HikerRule updated, {
    HikerDraftEntry? entry,
    String? keyword,
    String? targetUrl,
  }) onApplyDraft;
  final Future<void> Function(HikerRule updated)? onPersistRule;

  const HikerDraftInlineTuneSheet({
    super.key,
    required this.draftRule,
    this.currentEntry = HikerDraftEntry.home,
    this.currentKeyword = '',
    this.currentTargetUrl,
    required this.onApplyDraft,
    this.onPersistRule,
  });

  @override
  State<HikerDraftInlineTuneSheet> createState() => _HikerDraftInlineTuneSheetState();
}

class _HikerDraftInlineTuneSheetState extends State<HikerDraftInlineTuneSheet> {
  static const List<String> _quickColTypes = [
    'movie_3',
    'movie_2',
    'movie_1',
    'movie_1_left_pic',
    'text_2',
    'icon_2',
    'pic_1_full',
  ];

  late String _selectedColType;
  late HikerDraftEntry _selectedEntry;
  late TextEditingController _keywordCtrl;
  late TextEditingController _urlCtrl;
  late TextEditingController _findRuleCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selectedColType = widget.draftRule.colType.trim().isEmpty
        ? 'movie_3'
        : widget.draftRule.colType.trim();
    _selectedEntry = widget.currentEntry;
    _keywordCtrl = TextEditingController(text: widget.currentKeyword);
    _urlCtrl = TextEditingController(text: widget.currentTargetUrl ?? widget.draftRule.url);
    _findRuleCtrl = TextEditingController(text: widget.draftRule.findRule);
  }

  @override
  void dispose() {
    _keywordCtrl.dispose();
    _urlCtrl.dispose();
    _findRuleCtrl.dispose();
    super.dispose();
  }

  HikerRule _buildUpdatedRule() {
    return widget.draftRule.copyWith(
      colType: _selectedColType,
      url: _urlCtrl.text.trim(),
      findRule: _findRuleCtrl.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final allTypes = {
      ..._quickColTypes,
      ...ArticleColType.values.map((e) => e.name).take(24),
    }.toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('轻量微调', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('试跑入口', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: HikerDraftEntry.values.map((e) {
                  return ChoiceChip(
                    key: ValueKey('tune_entry_${e.name}'),
                    label: Text(e.name, style: const TextStyle(fontSize: 12)),
                    selected: e == _selectedEntry,
                    onSelected: (_) {
                      setState(() => _selectedEntry = e);
                    },
                  );
                }).toList(),
              ),
              if (_selectedEntry == HikerDraftEntry.search) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _keywordCtrl,
                  decoration: const InputDecoration(
                    labelText: '测试搜索关键词',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              const Text('卡片排版 (col_type)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: allTypes.take(12).map((ct) {
                  final selected = ct == _selectedColType;
                  return ChoiceChip(
                    label: Text(ct, style: const TextStyle(fontSize: 12)),
                    selected: selected,
                    onSelected: (_) {
                      setState(() => _selectedColType = ct);
                      widget.onApplyDraft(
                        _buildUpdatedRule(),
                        entry: _selectedEntry,
                        keyword: _keywordCtrl.text.trim(),
                      );
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: '主页 / 目标 URL',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _findRuleCtrl,
                maxLines: 4,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: const InputDecoration(
                  labelText: '解析规则 (find_rule)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('tune_apply_reload_btn'),
                      onPressed: () {
                        widget.onApplyDraft(
                          _buildUpdatedRule(),
                          entry: _selectedEntry,
                          keyword: _keywordCtrl.text.trim(),
                        );
                        Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('应用并重载'),
                    ),
                  ),
                  if (widget.onPersistRule != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saving
                            ? null
                            : () async {
                                setState(() => _saving = true);
                                try {
                                  await widget.onPersistRule!(_buildUpdatedRule());
                                  if (context.mounted) Navigator.of(context).pop();
                                } finally {
                                  if (mounted) setState(() => _saving = false);
                                }
                              },
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text('保存到库'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
