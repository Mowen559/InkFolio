import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 完整海阔规则 JSON 源码查看、格式化与双向应用标签页
class RuleEditorJsonTab extends StatefulWidget {
  final TextEditingController jsonController;
  final VoidCallback onSyncFromForm;
  final bool Function(String rawJson) onApplyToForm;

  const RuleEditorJsonTab({
    super.key,
    required this.jsonController,
    required this.onSyncFromForm,
    required this.onApplyToForm,
  });

  @override
  State<RuleEditorJsonTab> createState() => _RuleEditorJsonTabState();
}

class _RuleEditorJsonTabState extends State<RuleEditorJsonTab> {
  String? _jsonError;

  void _formatJson() {
    try {
      final decoded = jsonDecode(widget.jsonController.text);
      widget.jsonController.text = const JsonEncoder.withIndent('  ').convert(decoded);
      setState(() => _jsonError = null);
    } catch (e) {
      setState(() => _jsonError = 'JSON 格式化失败: $e');
    }
  }

  void _applyJson() {
    final ok = widget.onApplyToForm(widget.jsonController.text);
    setState(() => _jsonError = ok ? null : 'JSON 格式或结构无效，无法同步到表单');
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已将 JSON 修改同步至编辑表单')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  widget.onSyncFromForm();
                  setState(() => _jsonError = null);
                },
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: const Text('从表单刷新'),
              ),
              OutlinedButton.icon(
                onPressed: _formatJson,
                icon: const Icon(Icons.format_align_left_rounded, size: 16),
                label: const Text('格式化'),
              ),
              FilledButton.tonalIcon(
                onPressed: _applyJson,
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text('应用到表单'),
              ),
              IconButton(
                tooltip: '复制 JSON',
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.jsonController.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制规则 JSON')),
                  );
                },
              ),
            ],
          ),
        ),
        if (_jsonError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(_jsonError!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: TextField(
              key: const ValueKey('rule_json_source_textfield'),
              controller: widget.jsonController,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
              decoration: InputDecoration(
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
