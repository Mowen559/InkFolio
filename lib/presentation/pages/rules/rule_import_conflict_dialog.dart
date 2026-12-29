import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/import/rule_import_models.dart';

/// 规则导入同名 / 同 ID 冲突处理弹窗：
/// 默认建议修改名称后按新标题重新生成 ID 另存为新规则，也可显式覆盖更新原规则。
class RuleImportConflictDialog {
  RuleImportConflictDialog._();

  static Future<RuleImportConflictResolution?> show(
    BuildContext context,
    RuleImportConflict conflict,
  ) {
    return showDialog<RuleImportConflictResolution>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => _RuleImportConflictDialog(conflict: conflict),
    );
  }
}

class _RuleImportConflictDialog extends StatefulWidget {
  final RuleImportConflict conflict;
  const _RuleImportConflictDialog({required this.conflict});

  @override
  State<_RuleImportConflictDialog> createState() =>
      _RuleImportConflictDialogState();
}

class _RuleImportConflictDialogState
    extends State<_RuleImportConflictDialog> {
  late final TextEditingController _titleController;
  String? _errorMsg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.conflict.suggestedTitle);
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _saveAsNew() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMsg = '规则名称不能为空');
      return;
    }
    if (title == '未命名规则') {
      setState(() => _errorMsg = '请填写有效的规则名称');
      return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final existingTitle = await AppDatabase.instance.getRuleByTitle(title);
      if (existingTitle != null) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _errorMsg = '规则名称「$title」已存在，请修改名称';
        });
        return;
      }
      if (!mounted) return;
      // 新 ID 由导入服务按标题生成；若稳定哈希 ID 被历史规则占用，会自动追加序号避开主键
      Navigator.of(context).pop(RuleImportConflictResolution.renameAsNew(title));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = '校验名称失败: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final conflict = widget.conflict;
    final primaryExisting = conflict.primaryExisting;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(Icons.drive_file_rename_outline_rounded,
              color: theme.colorScheme.primary, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('规则名称冲突', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (conflict.hasSameTitle) ...[
                Text(
                  '已存在同名规则「${conflict.existingByTitle!.title}」。直接导入会更新原规则内容，或修改名称另存为新规则。',
                  style: TextStyle(fontSize: 12.5, color: theme.hintColor, height: 1.4),
                ),
                const SizedBox(height: 8),
              ],
              if (conflict.hasSameIdDifferentTitle) ...[
                Text(
                  '导入规则与已有规则「${conflict.existingById!.title}」使用了相同 ID（${conflict.incoming.id}），继续覆盖会替换原规则内容并保留原名称。',
                  style: TextStyle(fontSize: 12.5, color: theme.hintColor, height: 1.4),
                ),
                const SizedBox(height: 8),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '导入规则名称：${conflict.incoming.title}\n修改名称后将自动生成新的规则 ID，不会覆盖已有规则。',
                  style: const TextStyle(fontSize: 12, height: 1.4),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleController,
                enabled: !_busy,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: '新规则名称',
                  hintText: '请输入不重复的名称',
                  errorText: _errorMsg,
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
                onSubmitted: (_) => _saveAsNew(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(null),
          child: const Text('取消'),
        ),
        if (primaryExisting != null)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => Navigator.of(context).pop(
                      const RuleImportConflictResolution.overwriteExisting(),
                    ),
            child: const Text('覆盖更新原规则'),
          ),
        FilledButton(
          onPressed: _busy ? null : _saveAsNew,
          child: const Text('另存为新规则'),
        ),
      ],
    );
  }
}
