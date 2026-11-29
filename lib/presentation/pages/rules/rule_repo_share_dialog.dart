import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/market/rule_repo_contribution_service.dart';
import '../../../domain/models/rule.dart';

/// 分享规则到社区规则仓库对话框
class RuleRepoShareDialog extends StatefulWidget {
  final HikerRule rule;
  const RuleRepoShareDialog({super.key, required this.rule});

  static Future<void> show(BuildContext context, HikerRule rule) {
    return showDialog<void>(
      context: context,
      builder: (_) => RuleRepoShareDialog(rule: rule),
    );
  }

  @override
  State<RuleRepoShareDialog> createState() => _RuleRepoShareDialogState();
}

class _RuleRepoShareDialogState extends State<RuleRepoShareDialog> {
  late final TextEditingController _contributorCtrl;
  late final TextEditingController _versionCtrl;
  final TextEditingController _descCtrl = TextEditingController();
  late String _category;

  bool _submitting = false;
  String? _errorText;
  RuleRepoSubmissionResult? _result;

  @override
  void initState() {
    super.initState();
    _category = RuleRepoContributionService.inferCategory(widget.rule);
    _contributorCtrl = TextEditingController(
      text: RuleRepoContributionService.resolveDefaultContributor(),
    );
    final rawVer = widget.rule.version.trim();
    _versionCtrl = TextEditingController(text: rawVer.isNotEmpty ? rawVer : '1.0.0');
  }

  @override
  void dispose() {
    _contributorCtrl.dispose();
    _versionCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final desc = _descCtrl.text.trim();
    if (desc.isEmpty) {
      setState(() => _errorText = '请填写简短说明');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final res = await RuleRepoContributionService.instance.submitRule(
        rule: widget.rule,
        category: _category,
        version: _versionCtrl.text,
        description: desc,
        contributorName: _contributorCtrl.text,
      );
      if (mounted) setState(() => _result = res);
    } catch (e) {
      if (mounted) setState(() => _errorText = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text('分享到规则仓库', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: _result != null ? _buildResultView(theme, _result!) : _buildFormView(theme),
        ),
      ),
      actions: _result != null
          ? [
              if ((_result!.prUrl ?? '').isNotEmpty)
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _result!.prUrl!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制投递链接')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('复制链接'),
                ),
              if ((_result!.prUrl ?? '').isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => _openUrl(_result!.prUrl!),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(_result!.isFallback ? '前往提交' : '查看 PR'),
                ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('完成'),
              ),
            ]
          : [
              TextButton(
                onPressed: _submitting ? null : () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send_rounded, size: 16),
                label: Text(_submitting ? '提交中...' : '提交分享'),
              ),
            ],
    );
  }

  Widget _buildFormView(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '规则：${widget.rule.title} · 目标：${RuleRepoContributionService.defaultRepo}',
          style: TextStyle(fontSize: 12, color: theme.hintColor),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(
                  labelText: '规则分类',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final c in RuleRepoContributionService.categories)
                    DropdownMenuItem(value: c.value, child: Text(c.label)),
                ],
                onChanged: _submitting ? null : (v) => setState(() => _category = v ?? _category),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 110,
              child: TextField(
                controller: _versionCtrl,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: '版本号',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _contributorCtrl,
          enabled: !_submitting,
          decoration: const InputDecoration(
            labelText: '提交用户名',
            hintText: '未登录默认使用匿名用户',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _descCtrl,
          enabled: !_submitting,
          maxLines: 3,
          minLines: 2,
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
          decoration: InputDecoration(
            labelText: '简短说明 *',
            hintText: '简要说明规则用途、适配站点或本次更新内容',
            errorText: _errorText,
            border: const OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Widget _buildResultView(ThemeData theme, RuleRepoSubmissionResult res) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          res.isFallback ? Icons.open_in_browser_rounded : Icons.check_circle_rounded,
          size: 42,
          color: res.isFallback ? Colors.orange : Colors.green,
        ),
        const SizedBox(height: 10),
        Text(
          res.isFallback ? '已生成投递链接' : '已提交至规则仓库审核队列',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Text(
          res.message,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: theme.hintColor),
        ),
      ],
    );
  }
}
