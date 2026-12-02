import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/rule_clipboard_detector.dart';
import '../../components/tv_focusable_card.dart';
import 'cloud_invite_redeem_card.dart';
import 'cloud_share_drive_dialogs.dart';

/// 墨海用户侧规则云空间网盘页面（原生规则 & 紧凑全量备份）
class CloudShareDrivePage extends StatefulWidget {
  const CloudShareDrivePage({super.key});

  @override
  State<CloudShareDrivePage> createState() => _CloudShareDrivePageState();
}

class _CloudShareDrivePageState extends State<CloudShareDrivePage> {
  CloudShareDriveSummary? _drive;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await CloudShareDriveService.instance.fetchMyDrive();
      if (mounted) setState(() => _drive = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _tip(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }

  Future<void> _copyUri(String uri) async {
    RuleClipboardDetector.instance.markAsExported(uri);
    await Clipboard.setData(ClipboardData(text: uri));
    _tip('已复制云分享口令：$uri');
  }

  Future<void> _handleUploadNativeRule() async {
    final picked = await CloudShareDriveDialogs.pickNativeRuleSource(context);
    if (picked == null || !mounted) return;

    setState(() => _busy = true);
    try {
      if (picked.rule != null) {
        final res = await CloudShareDriveService.instance.shareOrReuseNativeRule(
          picked.rule!,
          cachedDrive: _drive,
          promptUploadOptions: (ruleTitle) async {
            if (!mounted) return null;
            return CloudShareDriveDialogs.promptUploadOptions(context, title: ruleTitle);
          },
        );
        if (res == null || !mounted) return;
        await _copyUri(res.entry.shareUri);
        final msg = switch (res.status) {
          CloudShareReuseStatus.reusedExisting => '云空间已存在该规则，已直接获取口令 ${res.entry.shareUri}',
          CloudShareReuseStatus.refreshedExpired => '原分享已过期，已自动刷新口令为 ${res.entry.shareUri}',
          CloudShareReuseStatus.repairedAndReused => '已自动补全云端规则内容，口令 ${res.entry.shareUri}',
          CloudShareReuseStatus.uploadedNew =>
            '上传成功，首次分享码 ${res.entry.initialShareCode}（计费 ${_fmtBytes(res.entry.billedSizeBytes)}）',
        };
        _tip(msg);
        await _reload();
        return;
      }

      final opts = await CloudShareDriveDialogs.promptUploadOptions(context, title: picked.title ?? '原生规则');
      if (opts == null || !mounted) return;
      final entry = await CloudShareDriveService.instance.uploadNativeJsonText(
        picked.rawJson!,
        title: picked.title,
        password: opts.password,
        expireDays: opts.expireDays,
      );
      await _copyUri(entry.shareUri);
      _tip('上传成功，首次分享码 ${entry.initialShareCode}（计费 ${_fmtBytes(entry.billedSizeBytes)}）');
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUploadCompactBackup() async {
    final opts = await CloudShareDriveDialogs.promptUploadOptions(context, title: '全量紧凑规则备份');
    if (opts == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final entry = await CloudShareDriveService.instance.uploadCompactFullBackup(
        password: opts.password,
        expireDays: opts.expireDays,
      );
      await _copyUri(entry.shareUri);
      _tip('备份压缩上传成功！原 JSON ${_fmtBytes(entry.rawSizeBytes)} → 云端计费 ${_fmtBytes(entry.billedSizeBytes)}');
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleReplaceFile(CloudShareFileEntry item) async {
    if (item.fileType == 'FULL_BACKUP') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('更新备份「${item.title}」?'),
          content: const Text('将用当前最新全部规则/源/足迹生成高压缩快照替换旧文件，旧文件将被删除并释放空间，当前分享码继续有效。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认更新')),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      setState(() => _busy = true);
      try {
        await CloudShareDriveService.instance.replaceWithCompactBackup(item.id, title: item.title);
        _tip('云备份已覆盖更新，旧文件已删除');
        await _reload();
      } catch (e) {
        _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    final picked = await CloudShareDriveDialogs.pickNativeRuleSource(
      context,
      dialogTitle: '选择新版规则替换「${item.title}」（将删除旧文件）',
    );
    if (picked?.rule == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await CloudShareDriveService.instance.replaceWithRule(item.id, picked!.rule!);
      _tip('规则文件已覆盖更新，旧文件已删除，分享码 ${item.activeShareCode} 继续有效');
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSettings(CloudShareFileEntry item) async {
    final res = await CloudShareDriveDialogs.promptFileSettings(context, item);
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await CloudShareDriveService.instance.updateSettings(
        item.id,
        expireDays: res.expireDays,
        clearExpireAt: res.clearExpire,
        password: res.password,
        clearPassword: res.clearPassword,
      );
      _tip('分享安全设置已更新');
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleResetCode(CloudShareFileEntry item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置分享码确认'),
        content: Text('当前生效的分享码 ${item.activeShareCode} 将立即作废并生成新分享码（首次上传码 ${item.initialShareCode} 仍会保留展示）。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认重置')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await CloudShareDriveService.instance.resetShareCode(item.id);
      await _copyUri(updated.shareUri);
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleDelete(CloudShareFileEntry item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${item.title}」?'),
        content: Text(
          '重要提醒：删除文件会导致对应的分享码（${item.activeShareCode}）立即失效，其他人将无法再通过该分享口令导入或还原！\n删除后将立即释放 ${_fmtBytes(item.billedSizeBytes)} 云空间。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除并失效分享码'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await CloudShareDriveService.instance.deleteFile(item.id);
      _tip('文件已删除，分享码 ${item.activeShareCode} 已失效');
      await _reload();
    } catch (e) {
      _tip(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final drive = _drive;
    final theme = Theme.of(context);
    final pct = (drive != null && drive.quotaBytes > 0)
        ? (drive.usedBytes / drive.quotaBytes).clamp(0.0, 1.0)
        : 0.0;
    final expireHint = formatQuotaExpireText(drive?.quotaExpireAt);

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的规则云空间'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _loading ? null : _reload),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.cloud_done_outlined, color: theme.colorScheme.primary),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('云空间配额（高压缩去重计费）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
                        if (drive != null)
                          Text('${_fmtBytes(drive.usedBytes)} / ${_fmtBytes(drive.quotaBytes)}',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: pct, minHeight: 7, borderRadius: BorderRadius.circular(4)),
                    if (expireHint.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('当前含限时云空间权益，最近到期时间：$expireHint',
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
                    ],
                    if (drive != null && drive.overQuota) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer.withOpacity(0.55),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '当前云空间已超限只读保护中（部分额度可能已过期）：已上传文件与分享口令安全保留，请兑换扩容或清理旧文件释放空间。',
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer),
                        ),
                      ),
                    ] else if (drive != null && !drive.quotaEnabled) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '当前账号规则云空间额度为 0 B（管理员未开启默认额度，且未通过含额度的邀请码获赠或手动开通）。',
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer),
                        ),
                      ),
                    ],
                    if (drive != null && !drive.inviteRedeemed) ...[
                      const SizedBox(height: 10),
                      CloudInviteRedeemCard(onRedeemed: _reload, compact: true),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        TvFocusable(
                          onTap: (_busy || !(drive?.quotaEnabled ?? false)) ? null : _handleUploadNativeRule,
                          borderRadius: BorderRadius.circular(10),
                          child: FilledButton.icon(
                            icon: const Icon(Icons.upload_file_rounded, size: 18),
                            label: const Text('上传规则'),
                            onPressed: (_busy || !(drive?.quotaEnabled ?? false)) ? null : _handleUploadNativeRule,
                          ),
                        ),
                        TvFocusable(
                          onTap: (_busy || !(drive?.quotaEnabled ?? false)) ? null : _handleUploadCompactBackup,
                          borderRadius: BorderRadius.circular(10),
                          child: FilledButton.tonalIcon(
                            icon: const Icon(Icons.compress_rounded, size: 18),
                            label: const Text('一键压缩上传全量备份'),
                            onPressed: (_busy || !(drive?.quotaEnabled ?? false)) ? null : _handleUploadCompactBackup,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '提示：分享口令默认永久有效；若在此删除文件、重置分享码或达到过期时间，原分享口令将立即失效。',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else if (drive == null || drive.files.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    children: [
                      Icon(Icons.folder_open_rounded, size: 40, color: theme.hintColor),
                      const SizedBox(height: 8),
                      Text('云空间暂无文件，上传规则或备份后将自动生成 dccloud:// 分享口令',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: theme.hintColor)),
                    ],
                  ),
                ),
              )
            else
              ...drive.files.map((item) => _buildFileCard(context, item)),
          ],
        ),
      ),
    );
  }

  Widget _buildFileCard(BuildContext context, CloudShareFileEntry item) {
    final theme = Theme.of(context);
    final isBackup = item.fileType == 'FULL_BACKUP';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(isBackup ? '全量备份' : '单条规则', style: const TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                if (item.passwordProtected) const Icon(Icons.lock_rounded, size: 16),
                if (item.expired)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('已过期', style: TextStyle(fontSize: 11, color: theme.colorScheme.error)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '首次分配码：${item.initialShareCode}   ·   当前口令：${item.shareUri}',
              style: TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 4),
            Text(
              '计费 ${_fmtBytes(item.billedSizeBytes)}（原始 ${_fmtBytes(item.rawSizeBytes)}） · 提取 ${item.downloadCount} 次'
              '${item.expireAt != null ? " · 过期 ${item.expireAt}" : " · 永久有效"}',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制口令'),
                  onPressed: () => _copyUri(item.shareUri),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.system_update_alt_rounded, size: 15),
                  label: const Text('更新文件'),
                  onPressed: _busy ? null : () => _handleReplaceFile(item),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.shield_outlined, size: 15),
                  label: const Text('密码/有效期'),
                  onPressed: _busy ? null : () => _handleSettings(item),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('重置分享码'),
                  onPressed: _busy ? null : () => _handleResetCode(item),
                ),
                TextButton.icon(
                  icon: Icon(Icons.delete_outline_rounded, size: 16, color: theme.colorScheme.error),
                  label: Text('删除', style: TextStyle(color: theme.colorScheme.error)),
                  onPressed: _busy ? null : () => _handleDelete(item),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
