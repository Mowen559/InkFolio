import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/market/community_plaza_service.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/toolkits/source_pool_share_codec.dart';
import '../pages/sync/cloud_auth_subpage.dart';

/// 源管理批量脱敏导出与通道 A（云6oooole / 云5oooole）短口令分享弹窗
class SourcePoolExportDialog extends StatefulWidget {
  final String title;
  final int itemCount;
  final String jsonPayload;
  final String suggestedFileName;
  final String plazaCategory;

  const SourcePoolExportDialog({
    super.key,
    required this.title,
    required this.itemCount,
    required this.jsonPayload,
    required this.suggestedFileName,
    this.plazaCategory = 'tool',
  });

  static Future<void> show(
    BuildContext context, {
    required String title,
    required int itemCount,
    required String jsonPayload,
    required String suggestedFileName,
    String plazaCategory = 'tool',
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => SourcePoolExportDialog(
        title: title,
        itemCount: itemCount,
        jsonPayload: jsonPayload,
        suggestedFileName: suggestedFileName,
        plazaCategory: plazaCategory,
      ),
    );
  }

  @override
  State<SourcePoolExportDialog> createState() => _SourcePoolExportDialogState();
}

class _SourcePoolExportDialogState extends State<SourcePoolExportDialog> {
  bool _uploading = false;
  String? _statusText;

  Future<void> _copyJson() async {
    RuleClipboardDetector.instance.markAsExported(widget.jsonPayload);
    await Clipboard.setData(ClipboardData(text: widget.jsonPayload));
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('已复制「${widget.title}」（${widget.itemCount} 条）脱敏 JSON')),
    );
  }

  Future<void> _shareShortCode() async {
    if (_uploading) return;
    setState(() {
      _uploading = true;
      _statusText = '正在生成云剪贴板短口令...';
    });
    final res = await SourcePoolShareCodec.generateShortCommand(
      title: widget.title,
      itemCount: widget.itemCount,
      jsonPayload: widget.jsonPayload,
    );
    RuleClipboardDetector.instance.markAsExported(res.command);
    await Clipboard.setData(ClipboardData(text: res.command));
    if (!mounted) return;
    setState(() => _uploading = false);
    Navigator.of(context).pop();
    final hint = res.isCloudShort
        ? '已复制短口令（${res.cloudToken}）'
        : '云剪贴板暂不可用，已自动降级复制离线完整口令';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(hint)));
  }

  Future<void> _publishToPlaza() async {
    if (_uploading) return;
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    setState(() {
      _uploading = true;
      _statusText = '正在托管脱敏短口令并发布到社区广场...';
    });
    try {
      final res = await SourcePoolShareCodec.generateShortCommand(
        title: widget.title,
        itemCount: widget.itemCount,
        jsonPayload: widget.jsonPayload,
      );
      if (!res.isCloudShort) {
        if (mounted) {
          setState(() {
            _uploading = false;
            _statusText = '云剪贴板暂不可用，无法生成短口令发布广场，请稍后重试或导出 JSON';
          });
        }
        return;
      }
      final outcome = await CommunityPlazaService.instance.publishShare(
        fileType: 'SHORT_TOKEN',
        contentText: res.command,
        title: widget.title,
        summary: '共 ${widget.itemCount} 条脱敏源配置',
        visibility: 'PUBLIC',
        category: widget.plazaCategory,
        authorPrice: 0,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(outcome.rewardGranted ? '已发布到社区广场（+${outcome.rewardAmount} 墨水）' : '已发布到社区广场')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _statusText = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _saveJsonFile() async {
    try {
      final path = await SourcePoolShareCodec.exportToJsonFile(
        suggestedFileName: widget.suggestedFileName,
        jsonPayload: widget.jsonPayload,
      );
      if (!mounted || path == null) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('已导出至 $path')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusText = '导出文件失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('导出 / 分享（${widget.itemCount} 条）'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer.withOpacity(0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              '已自动脱敏密钥、账号与密码，防止敏感凭据泄露。',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const Icon(Icons.data_object_rounded),
            title: const Text('复制脱敏 JSON'),
            subtitle: const Text('适合备份或粘贴导入'),
            enabled: !_uploading,
            onTap: _copyJson,
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: _uploading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_upload_outlined),
            title: const Text('生成短口令（云6oooole）'),
            subtitle: const Text('免登录托管 PasteMe / cmd.im，失败自动降级离线口令'),
            enabled: !_uploading,
            onTap: _shareShortCode,
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const Icon(Icons.public_rounded),
            title: const Text('发布到社区广场'),
            subtitle: const Text('托管脱敏云短口令后公开分享（需登录）'),
            enabled: !_uploading,
            onTap: _publishToPlaza,
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: const Icon(Icons.save_alt_rounded),
            title: const Text('导出为 .json 文件'),
            subtitle: const Text('保存到本地文件夹'),
            enabled: !_uploading,
            onTap: _saveJsonFile,
          ),
          if (_statusText != null) ...[
            const SizedBox(height: 6),
            Text(_statusText!, style: TextStyle(fontSize: 12, color: theme.hintColor)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _uploading ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
