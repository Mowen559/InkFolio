import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'dsl_resource_pack_edit_sheet.dart';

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
  late final TextEditingController _backupCtrl;
  late bool _proxyEnabled;
  DslResourcePack? _parentPack;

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
    _backupCtrl = TextEditingController(text: entry.backupUrls.join('\n'));
    _proxyEnabled = entry.proxyEnabled;
    if (entry.packId.isNotEmpty) {
      DslResourcePackStore.findById(entry.packId).then((pack) {
        if (mounted && pack != null) setState(() => _parentPack = pack);
      });
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    _groupCtrl.dispose();
    _userCtrl.dispose();
    _secretCtrl.dispose();
    _extCtrl.dispose();
    _backupCtrl.dispose();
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
              _field(_backupCtrl, '备用地址（每行一条，可选）', maxLines: 2),
              _field(_extCtrl, '扩展参数 ext（可选）', maxLines: 3),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('网络代理', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('这个源的请求与播放优先走代理', style: TextStyle(fontSize: 11.5)),
                value: _proxyEnabled,
                onChanged: (v) => setState(() => _proxyEnabled = v),
              ),
              if (_parentPack != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.inventory_2_outlined, size: 17),
                      label: Text('编辑所属订阅包「${_parentPack!.title}」'),
                      onPressed: () async {
                        final pack = _parentPack!;
                        final nav = Navigator.of(context);
                        nav.pop();
                        await DslResourcePackEditSheet.show(nav.context, pack);
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final payload = const JsonEncoder.withIndent('  ').convert(entry.toJson(redactSecret: true));
            await Clipboard.setData(ClipboardData(text: payload));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已复制「${entry.title}」配置')),
              );
            }
          },
          child: const Text('导出/分享'),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final nextTitle = _titleCtrl.text.trim();
            if (nextTitle.isEmpty) return;
            final backups = _backupCtrl.text
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            Navigator.of(context).pop(entry.copyWith(
              title: nextTitle,
              baseUrl: _urlCtrl.text.trim(),
              group: _groupCtrl.text.trim(),
              username: _userCtrl.text.trim(),
              secret: _secretCtrl.text.trim(),
              backupUrls: backups,
              proxyEnabled: _proxyEnabled,
              ext: _extCtrl.text.trim(),
            ));
          },
          child: const Text('保存修改'),
        ),
      ],
    );
  }
}
