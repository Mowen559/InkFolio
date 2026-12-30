import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/updater/app_update_service.dart';
import '../../../core/updater/release_mirror.dart';
import '../../../core/updater/release_models.dart';
import 'app_update_dialog_sections.dart';
import 'app_update_mirror_sheet.dart';

/// 软件内更新检测与多平台镜像加速下载弹窗（极简自适应布局）
class AppUpdateDialog extends StatefulWidget {
  final UpdateCheckResult? initialResult;
  const AppUpdateDialog({super.key, this.initialResult});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const AppUpdateDialog(),
    );
  }

  /// 清理 Release Notes 的 Markdown 标题与加粗标记（避免 Dart `replaceAll` 输出字面量 `$1`）
  static String cleanNotes(String raw) => raw
      .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
      .replaceAllMapped(RegExp(r'\*\*([^*]+)\*\*'), (m) => m.group(1) ?? '')
      .trim();

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _checking = false;
  String? _errorMsg;
  UpdateCheckResult? _checkResult;
  bool _showAllAssets = false;
  bool _showNotes = false;

  ReleaseAsset? _downloadingAsset;
  ReleaseAsset? _downloadedAsset;
  DownloadProgress? _progress;
  CancelToken? _cancelToken;
  String? _downloadedPath;
  String? _downloadError;
  String? _externalInstallNotice;

  @override
  void initState() {
    super.initState();
    if (widget.initialResult != null) {
      _checkResult = widget.initialResult;
      _showNotes = widget.initialResult!.hasUpdate;
    } else {
      _checkNow();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('dialog_closed');
    super.dispose();
  }

  Future<void> _checkNow() async {
    setState(() {
      _checking = true;
      _errorMsg = null;
    });
    try {
      final res = await AppUpdateService.instance.checkLatestRelease();
      if (mounted) {
        setState(() {
          _checkResult = res;
          _showNotes = res.hasUpdate;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _errorMsg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _startDownload(ReleaseAsset asset) async {
    if (_downloadingAsset != null) return;
    final token = CancelToken();
    setState(() {
      _downloadingAsset = asset;
      _downloadedAsset = null;
      _progress = DownloadProgress(receivedBytes: 0, totalBytes: asset.sizeBytes, bytesPerSecond: 0);
      _cancelToken = token;
      _downloadedPath = null;
      _downloadError = null;
      _externalInstallNotice = null;
    });
    try {
      final path = await AppUpdateService.instance.downloadAsset(
        asset: asset,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        cancelToken: token,
      );
      if (mounted) {
        setState(() {
          _downloadedPath = path;
          _downloadedAsset = asset;
          _downloadingAsset = null;
          _cancelToken = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final isCancelled = e is DioException && e.type == DioExceptionType.cancel;
      final rawErr = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _downloadingAsset = null;
        _cancelToken = null;
        _downloadError = isCancelled
            ? '已取消下载'
            : (rawErr.contains('SHA-256') ? rawErr : '下载失败，请切换镜像节点或使用浏览器下载');
      });
    }
  }

  Future<void> _openDownloaded() async {
    final path = _downloadedPath;
    if (path == null) return;
    final res = await AppUpdateService.instance.installOrOpenFile(path);
    if (!mounted) return;
    if (res.status == InstallActionStatus.externalInstallRequired) {
      setState(() => _externalInstallNotice = res.message);
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
  }

  Future<void> _pickMirror() async {
    await AppUpdateMirrorSheet.show(context);
    if (mounted) setState(() {});
  }

  void _copyAcceleratedLink(ReleaseAsset asset) {
    final url = ReleaseMirror.applyMirror(asset.downloadUrl, AppSettings.instance.updateMirrorPrefix);
    Clipboard.setData(ClipboardData(text: url));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${asset.platform.label} 下载链接')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mirrorName = ReleaseMirror.describePrefix(AppSettings.instance.updateMirrorPrefix);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('检查更新', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _cancelToken?.cancel('user_closed');
                      Navigator.pop(context);
                    },
                    icon: Icon(Icons.close_rounded, size: 20, color: theme.hintColor),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(child: SingleChildScrollView(child: _buildBody(theme))),
              const SizedBox(height: 10),
              Divider(height: 1, color: theme.dividerColor.withAlpha(110)),
              const SizedBox(height: 4),
              _buildFooterBar(mirrorName),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooterBar(String mirrorName) {
    return Row(
      children: [
        Flexible(
          child: TextButton.icon(
            onPressed: _downloadingAsset != null ? null : _pickMirror,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.speed_rounded, size: 15),
            label: Text(mirrorName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
          ),
        ),
        const Spacer(),
        TextButton.icon(
          onPressed: (_checking || _downloadingAsset != null) ? null : _checkNow,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: const Icon(Icons.refresh_rounded, size: 15),
          label: const Text('重新检测', style: TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_checking) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 36),
        child: Column(
          children: [
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(height: 12),
            Text('正在检查新版本...', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }
    if (_errorMsg != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            const Icon(Icons.cloud_off_rounded, size: 38, color: Colors.orange),
            const SizedBox(height: 10),
            Text(_errorMsg!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: _pickMirror, child: const Text('切换加速镜像')),
          ],
        ),
      );
    }
    final res = _checkResult;
    if (res == null) return const SizedBox.shrink();
    final cleanedNotes = AppUpdateDialog.cleanNotes(res.release.releaseNotes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        UpdateVersionCard(
          result: res,
          isDownloading: _downloadingAsset != null,
          onDownload: _startDownload,
        ),
        if (_downloadingAsset != null || _downloadedPath != null || _downloadError != null) ...[
          const SizedBox(height: 12),
          UpdateDownloadProgressCard(
            isDownloading: _downloadingAsset != null,
            progress: _progress,
            downloadedPath: _downloadedPath,
            downloadError: _downloadError,
            externalInstallNotice: _externalInstallNotice,
            onCancel: () => _cancelToken?.cancel('user_cancelled'),
            onOpenFile: _openDownloaded,
            onRevealFolder: () async {
              final path = _downloadedPath;
              if (path == null) return;
              final opened = await AppUpdateService.instance.revealInFolder(path);
              if (!opened && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('未检测到可用文件管理器，安装包已保存至：$path')),
                );
              }
            },
            onCopyLink: _downloadedAsset != null ? () => _copyAcceleratedLink(_downloadedAsset!) : null,
          ),
        ],
        if (cleanedNotes.isNotEmpty) ...[
          const SizedBox(height: 10),
          UpdateToggleSection(
            title: '更新说明',
            expanded: _showNotes,
            onTap: () => setState(() => _showNotes = !_showNotes),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 110),
              child: SingleChildScrollView(
                child: Text(
                  cleanedNotes,
                  style: TextStyle(fontSize: 12, height: 1.5, color: theme.colorScheme.onSurface.withAlpha(195)),
                ),
              ),
            ),
          ),
        ],
        if (res.release.assets.isNotEmpty) ...[
          const SizedBox(height: 8),
          UpdateToggleSection(
            title: '全平台安装包 (${res.release.assets.length})',
            expanded: _showAllAssets,
            onTap: () => setState(() => _showAllAssets = !_showAllAssets),
            child: Column(
              children: [
                for (final a in res.release.assets)
                  UpdateAssetRow(
                    asset: a,
                    isRecommended: a == res.recommendedAsset,
                    disableDownload: _downloadingAsset != null,
                    onDownload: () => _startDownload(a),
                    onCopyLink: () => _copyAcceleratedLink(a),
                    onOpenBrowser: () => AppUpdateService.instance.openInBrowser(a.downloadUrl),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
