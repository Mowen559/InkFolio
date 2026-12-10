import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/market/rule_repo_contribution_service.dart';
import '../../../core/market/rule_repo_github_direct_helper.dart';
import '../../../domain/models/rule.dart';
import 'rule_repo_token_tile.dart';

/// 分享规则到社区规则仓库对话框
class RuleRepoShareDialog extends StatefulWidget {
  final HikerRule rule;
  @visibleForTesting
  final RuleRepoSubmissionResult? initialResult;

  const RuleRepoShareDialog({
    super.key,
    required this.rule,
    this.initialResult,
  });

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
  final TextEditingController _tokenCtrl = TextEditingController();
  late String _category;

  bool _submitting = false;
  bool _copied = false;
  String? _errorText;
  RuleRepoSubmissionResult? _result;

  @override
  void initState() {
    super.initState();
    _result = widget.initialResult;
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
    _tokenCtrl.dispose();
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
      final token = _tokenCtrl.text.trim();
      await RuleRepoGithubDirectHelper.saveToken(token);
      final res = await RuleRepoContributionService.instance.submitRule(
        rule: widget.rule,
        category: _category,
        version: _versionCtrl.text,
        description: desc,
        contributorName: _contributorCtrl.text,
        personalToken: token,
      );
      if (res.requiresManualPaste && (res.manualPastePayload ?? '').isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: res.manualPastePayload!));
      }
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

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制投递链接')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(theme),
              const SizedBox(height: 14),
              if (_result != null)
                _buildResultView(theme, _result!)
              else
                _buildFormView(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final primary = theme.colorScheme.primary;
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: primary.withOpacity(0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.publish_rounded, size: 18, color: primary),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            '分享到规则仓库',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, size: 20, color: theme.hintColor),
          tooltip: '关闭',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration(
    ThemeData theme, {
    required String label,
    String? hint,
    String? errorText,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    final fillColor = isDark ? Colors.white.withOpacity(0.05) : const Color(0xFFF8FAFC);
    final borderSide = BorderSide(color: theme.dividerColor.withOpacity(0.75));
    final radius = BorderRadius.circular(12);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: errorText,
      isDense: true,
      filled: true,
      fillColor: fillColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: radius, borderSide: borderSide),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: borderSide),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
      ),
    );
  }

  Widget _buildFormView(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: colorScheme.primary.withOpacity(isDark ? 0.12 : 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.primary.withOpacity(0.18)),
          ),
          child: Row(
            children: [
              Icon(Icons.extension_outlined, size: 16, color: colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '当前规则：${widget.rule.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: colorScheme.onSurface),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _category,
                isExpanded: true,
                decoration: _fieldDecoration(theme, label: '规则分类'),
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
                decoration: _fieldDecoration(theme, label: '版本号'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _contributorCtrl,
          enabled: !_submitting,
          decoration: _fieldDecoration(
            theme,
            label: '提交用户名',
            hint: '未登录默认使用匿名用户',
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
          decoration: _fieldDecoration(
            theme,
            label: '简短说明 *',
            hint: '简要说明规则用途、适配站点或本次更新内容',
            errorText: _errorText,
          ),
        ),
        const SizedBox(height: 8),
        RuleRepoTokenTile(controller: _tokenCtrl, disabled: _submitting),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
              icon: _submitting
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_rounded, size: 16),
              label: Text(_submitting ? '提交中...' : '提交分享'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildResultView(ThemeData theme, RuleRepoSubmissionResult res) {
    final statusColor = res.isFallback ? const Color(0xFFF59E0B) : const Color(0xFF10B981);
    final cleanMessage = res.message
        .replaceFirst(RegExp(r'^[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\s]+', unicode: true), '')
        .trim();
    final prUrl = (res.prUrl ?? '').trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: statusColor.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              res.isFallback ? Icons.open_in_browser_rounded : Icons.check_circle_rounded,
              size: 36,
              color: statusColor,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          res.isFallback ? '已生成投递链接' : '已提交至规则仓库审核队列',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          cleanMessage.isNotEmpty ? cleanMessage : res.message,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.45, color: theme.hintColor),
        ),
        if (prUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildResultLinkCard(theme, res, prUrl, statusColor),
        ],
        const SizedBox(height: 20),
        _buildResultActions(res, prUrl),
      ],
    );
  }

  Widget _buildResultLinkCard(
    ThemeData theme,
    RuleRepoSubmissionResult res,
    String prUrl,
    Color statusColor,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF8FAFC);
    final titleText = res.isFallback
        ? '备用投递链接'
        : (res.prNumber != null ? '社区审核单 #${res.prNumber}' : '社区审核单');

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor.withOpacity(0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                res.isFallback ? Icons.assignment_outlined : Icons.merge_type_rounded,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  titleText,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  res.isFallback ? '待确认提交' : '审核队列中',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  res.isFallback ? '链接已生成，可复制或前往页面提交' : '链接已就绪，可复制或前往查看进度',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => _copyLink(prUrl),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _copied ? Icons.check_rounded : Icons.copy_rounded,
                        size: 13,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _copied ? '已复制' : '复制链接',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildResultActions(RuleRepoSubmissionResult res, String prUrl) {
    if (prUrl.isEmpty) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('完成'),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _openUrl(prUrl),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: Text(res.isFallback ? '前往提交' : '查看 PR'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('完成'),
          ),
        ),
      ],
    );
  }
}
