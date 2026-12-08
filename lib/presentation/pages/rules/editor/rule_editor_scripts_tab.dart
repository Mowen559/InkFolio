import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_validator.dart';
import 'rule_code_fullscreen_editor.dart';

/// 脚本字段描述符
class RuleScriptFieldSpec {
  final String fieldName;
  final String label;
  final String subtitle;
  final TextEditingController controller;
  final bool warnMissingResult;

  const RuleScriptFieldSpec({
    required this.fieldName,
    required this.label,
    required this.subtitle,
    required this.controller,
    this.warnMissingResult = false,
  });
}

/// 规则脚本编辑卡片标签页（对标海阔视界五大解析规则槽位）
class RuleEditorScriptsTab extends StatelessWidget {
  final List<RuleScriptFieldSpec> fields;
  final List<String> availablePagePaths;
  final ValueChanged<String>? onJumpToPage;
  final VoidCallback onChanged;

  const RuleEditorScriptsTab({
    super.key,
    required this.fields,
    this.availablePagePaths = const [],
    this.onJumpToPage,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: fields.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, idx) {
        final spec = fields[idx];
        final issues = HikerRuleValidator.validateScriptSnippet(
          spec.fieldName,
          spec.controller.text,
          warnMissingResult: spec.warnMissingResult,
        );
        final hasErr = issues.any((e) => e.severity == 'error');
        final hasWarn = issues.any((e) => e.severity == 'warning');

        return Card(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            spec.label,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            spec.subtitle,
                            style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                          ),
                        ],
                      ),
                    ),
                    if (hasErr)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Chip(
                          label: Text('语法异常', style: TextStyle(fontSize: 11)),
                          backgroundColor: Color(0x33F44336),
                          visualDensity: VisualDensity.compact,
                        ),
                      )
                    else if (hasWarn)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Chip(
                          label: Text('提示', style: TextStyle(fontSize: 11)),
                          backgroundColor: Color(0x33FFC107),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    FilledButton.tonalIcon(
                      key: ValueKey('open_code_editor_${spec.fieldName}'),
                      onPressed: () async {
                        final updated = await RuleCodeFullscreenEditor.open(
                          context,
                          fieldName: spec.fieldName,
                          fieldLabel: spec.label,
                          initialCode: spec.controller.text,
                          warnMissingResult: spec.warnMissingResult,
                          availablePagePaths: availablePagePaths,
                          onJumpToPage: onJumpToPage,
                        );
                        if (updated != null) {
                          spec.controller.text = updated;
                          onChanged();
                        }
                      },
                      icon: const Icon(Icons.code_rounded, size: 16),
                      label: const Text('高亮编辑'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: spec.controller,
                  maxLines: 5,
                  minLines: 3,
                  onChanged: (_) => onChanged(),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '可在此直接输入，或点击右上角「高亮编辑」使用代码高亮与片段栏',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                if (issues.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    issues.first.message,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: hasErr ? Colors.redAccent : Colors.amber.shade700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
