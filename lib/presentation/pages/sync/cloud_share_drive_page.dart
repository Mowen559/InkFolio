import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/cloud_share_import_coordinator.dart';
import '../../../core/market/rule_clipboard_detector.dart';
import 'cloud_auth_subpage.dart';
import 'cloud_share_drive_dialogs.dart';
import 'cloud_share_file_card.dart';
import 'cloud_share_upload_progress_card.dart';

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
  String? _pullingTitle;
  CloudDriveFileFilter _filter = CloudDriveFileFilter.all;
  CloudUploadProgress? _uploadProgress;
  CancelToken? _uploadCancelToken;

  int get _effectiveMinRate =>
      _drive?.uploadMinBytesPerSec ?? CloudShareUploadStreamHelper.defaultMinBytesPerSecond;
  int get _effectiveMaxRate =>
      _drive?.uploadMaxBytesPerSec ?? CloudShareUploadStreamHelper.defaultMaxBytesPerSecond;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      if (mounted) {
        setState(() {
          _drive = null;
          _error = null;
          _loading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await CloudShareDriveService.instance.fetchMyDrive();
      if (mounted) setState(() => _drive = data);
    } catch (e) {
      if (mounted) setState(() => _error = CloudShareDriveService.formatError(e));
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
      _tip(CloudShareDriveService.formatError(e), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runManagedBackupUpload(
    Future<void> Function(CancelToken cancelToken, void Function(CloudUploadProgress) onProgress) runner,
  ) async {
    final cancelToken = CancelToken();
    setState(() {
      _busy = true;
      _uploadCancelToken = cancelToken;
      _uploadProgress = CloudUploadProgress(
        stage: CloudUploadStage.compressing,
        sentBytes: 0,
        totalBytes: 0,
        bytesPerSecond: 0,
        minRateBytesPerSec: _effectiveMinRate,
        maxRateBytesPerSec: _effectiveMaxRate,
      );
    });
    try {
      await runner(cancelToken, (p) {
        if (mounted) setState(() => _uploadProgress = p);
      });
    } catch (e) {
      _tip(CloudShareDriveService.formatError(e), isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploadCancelToken = null;
          _uploadProgress = null;
        });
      }
    }
  }

  Future<void> _handleUploadCompactBackup() async {
    final opts = await CloudShareDriveDialogs.promptUploadOptions(context, title: '规则数据备份');
    if (opts == null || !mounted) return;
    await _runManagedBackupUpload((cancelToken, onProgress) async {
      final entry = await CloudShareDriveService.instance.uploadCompactFullBackup(
        password: opts.password,
        expireDays: opts.expireDays,
        minBytesPerSecond: _effectiveMinRate,
        maxBytesPerSecond: _effectiveMaxRate,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
      await _copyUri(entry.shareUri);
      _tip('备份流式上传成功！原 JSON ${_fmtBytes(entry.rawSizeBytes)} → 云端计费 ${_fmtBytes(entry.billedSizeBytes)}');
      await _reload();
    });
  }

  Future<void> _handleReplaceFile(CloudShareFileEntry item) async {
    if (item.fileType == 'FULL_BACKUP') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('更新备份「${item.title}」?'),
          content: const Text('将用当前最新全部规则/源/足迹生成高压缩快照流式覆盖旧文件，旧文件将被删除并释放空间，当前分享码继续有效。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认更新')),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      await _runManagedBackupUpload((cancelToken, onProgress) async {
        await CloudShareDriveService.instance.replaceWithCompactBackup(
          item.id,
          title: item.title,
          minBytesPerSecond: _effectiveMinRate,
          maxBytesPerSecond: _effectiveMaxRate,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        _tip('云备份已流式覆盖更新，旧文件已删除');
        await _reload();
      });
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
      _tip(CloudShareDriveService.formatError(e), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runBusyTask(Future<void> Function() task) async {
    setState(() => _busy = true);
    try {
      await task();
    } catch (e) {
      _tip(CloudShareDriveService.formatError(e), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSettings(CloudShareFileEntry item) async {
    final res = await CloudShareDriveDialogs.promptFileSettings(context, item);
    if (res == null || !mounted) return;
    await _runBusyTask(() async {
      await CloudShareDriveService.instance.updateSettings(
        item.id,
        expireDays: res.expireDays,
        clearExpireAt: res.clearExpire,
        password: res.password,
        clearPassword: res.clearPassword,
      );
      _tip('分享安全设置已更新');
      await _reload();
    });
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
    await _runBusyTask(() async {
      final updated = await CloudShareDriveService.instance.resetShareCode(item.id);
      await _copyUri(updated.shareUri);
      await _reload();
    });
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
    await _runBusyTask(() async {
      await CloudShareDriveService.instance.deleteFile(item.id);
      _tip('文件已删除，分享码 ${item.activeShareCode} 已失效');
      await _reload();
    });
  }

  Future<void> _handleRestoreFile(CloudShareFileEntry item) async {
    setState(() {
      _busy = true;
      _pullingTitle = item.title;
    });
    try {
      await CloudShareImportCoordinator.pullAndPromptRestore(
        context,
        item,
        onPullFinished: () {
          if (mounted) setState(() => _pullingTitle = null);
        },
      );
    } catch (e) {
      _tip(CloudShareDriveService.formatError(e), isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pullingTitle = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final drive = _drive;
    final theme = Theme.of(context);
    final loggedIn = CloudAuthService.instance.isLoggedIn;

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的规则云空间'),
        actions: [
          if (loggedIn)
            IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _loading ? null : _reload),
        ],
      ),
      body: !loggedIn
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 48, color: theme.hintColor),
                    const SizedBox(height: 12),
                    const Text('尚未登录云端通行证', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                      '登录云端通行证后可上传、管理并跨端同步您的个人规则云空间。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const CloudAuthSubpage()))
                          .then((_) => _reload()),
                      child: const Text('前往登录'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
        onRefresh: _reload,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = DeepBreakpoints.canSplitColumns(constraints.maxWidth);
            return ListView(
              padding: EdgeInsets.symmetric(
                horizontal: isWide ? 20 : 12,
                vertical: isWide ? 14 : 10,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CloudShareDriveQuotaCard(
                          drive: drive,
                          busy: _busy,
                          error: _error,
                          pullingTitle: _pullingTitle,
                          uploadProgress: _uploadProgress,
                          onReload: _reload,
                          onUploadRule: _handleUploadNativeRule,
                          onUploadBackup: _handleUploadCompactBackup,
                          onCancelUpload: _uploadCancelToken == null || (_uploadCancelToken?.isCancelled ?? false)
                              ? null
                              : () => _uploadCancelToken?.cancel('用户主动取消上传'),
                        ),
                        const SizedBox(height: 10),
                        if (_loading)
                          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                        else if (drive == null || drive.files.isEmpty)
                          Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                children: [
                                  Icon(Icons.folder_open_rounded, size: 40, color: theme.hintColor),
                                  const SizedBox(height: 8),
                                  Text('云空间暂无文件，上传规则或备份后将自动生成 dccloud:// 分享口令',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 13, color: theme.hintColor)),
                                ],
                              ),
                            ),
                          )
                        else
                          CloudShareDriveFileList(
                            allFiles: drive.files,
                            filter: _filter,
                            onFilterChanged: (f) => setState(() => _filter = f),
                            busy: _busy,
                            onRestore: _handleRestoreFile,
                            onCopy: (item) => _copyUri(item.shareUri),
                            onReplace: _handleReplaceFile,
                            onSettings: _handleSettings,
                            onResetCode: _handleResetCode,
                            onDelete: _handleDelete,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static String _fmtBytes(int bytes) => CloudShareUploadStreamHelper.formatBytes(bytes);
}
