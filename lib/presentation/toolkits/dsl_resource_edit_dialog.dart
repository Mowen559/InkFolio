import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';

/// 影客 / 自由壳单个本地资源编辑弹窗（支持改名、改接口地址/路径、分组与扩展配置）
class DslResourceEditDialog {
  DslResourceEditDialog._();

  static Future<ToolkitResourceEntry?> show(
    BuildContext context,
    ToolkitResourceEntry entry,
  ) async {
    final updated = await showDialog<ToolkitResourceEntry>(
      context: context,
      builder: (_) => _DslResourceEditDialogBody(entry: entry),
    );
    if (updated == null) return null;
    return DslResourceSourceStore.upsert(updated);
  }
}

class _DslResourceEditDialogBody extends StatefulWidget {
  final ToolkitResourceEntry entry;
  const _DslResourceEditDialogBody({required this.entry});

  @override
  State<_DslResourceEditDialogBody> createState() => _DslResourceEditDialogBodyState();
}

class _DslResourceEditDialogBodyState extends State<_DslResourceEditDialogBody> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _secretCtrl;
  late final TextEditingController _extCtrl;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _titleCtrl = TextEditingController(text: entry.title);
    _urlCtrl = TextEditingController(text: entry.baseUrl);
    _groupCtrl = TextEditingController(text: entry.group);
    _userCtrl = TextEditingController(text: entry.username);
    _secretCtrl = TextEditingController(text: entry.secret);
    _extCtrl = TextEditingController(text: entry.ext);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    _groupCtrl.dispose();
    _userCtrl.dispose();
    _secretCtrl.dispose();
    _extCtrl.dispose();
    super.dispose();
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    String? hint,
    bool autofocus = false,
    bool obscure = false,
    int maxLines = 1,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: ctrl,
          autofocus: autofocus,
          obscureText: obscure && maxLines == 1,
          maxLines: maxLines,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('编辑${entry.badgeLabel}资源', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _field(_titleCtrl, '名称', autofocus: true),
              _field(_urlCtrl, entry.kind == 'tvbox_py' || entry.kind == 'tvbox_cat' ? '脚本路径或接口地址' : '接口地址 / URL'),
              _field(_groupCtrl, '分组', hint: '例如：常用源 / 4K / 备用'),
              _field(_userCtrl, '账号（可选）'),
              _field(_secretCtrl, '密码 / Token / Cookie（可选）', obscure: true),
              _field(_extCtrl, '扩展参数 ext（可选）', maxLines: 3),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final nextTitle = _titleCtrl.text.trim();
            if (nextTitle.isEmpty) return;
            Navigator.of(context).pop(entry.copyWith(
              title: nextTitle,
              baseUrl: _urlCtrl.text.trim(),
              group: _groupCtrl.text.trim(),
              username: _userCtrl.text.trim(),
              secret: _secretCtrl.text.trim(),
              ext: _extCtrl.text.trim(),
            ));
          },
          child: const Text('保存修改'),
        ),
      ],
    );
  }
}
