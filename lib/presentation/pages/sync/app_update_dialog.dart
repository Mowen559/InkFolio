import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/updater/app_update_service.dart';
import '../../../core/updater/release_mirror.dart';
import '../../../core/updater/release_models.dart';
import 'app_update_mirror_sheet.dart';

/// 软件内更新检测与多平台镜像加速下载中心
class AppUpdateDialog extends StatefulWidget {
  final UpdateCheckResult? initialResult;
  const AppUpdateDialog({super.key, this.initialResult});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AppUpdateDialog(),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _checking = false;
  String? _errorMsg;
  UpdateCheckResult? _checkResult;

  ReleaseAsset? _downloadingAsset;
  DownloadProgress? _progress;
  CancelToken? _cancelToken;
  String? _downloadedPath;
  String? _downloadError;

  @override
  void initState() {
    super.initState();
    if (widget.initialResult != null) {
      _checkResult = widget.initialResult;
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
      if (mounted) setState(() => _checkResult = res);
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
      _progress = DownloadProgress(receivedBytes: 0, totalBytes: asset.sizeBytes, bytesPerSecond: 0);
      _cancelToken = token;
      _downloadedPath = null;
      _downloadError = null;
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
          _downloadingAsset = null;
          _cancelToken = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final isCancelled = e is DioException && e.type == DioExceptionType.cancel;
      setState(() {
        _downloadingAsset = null;
        _cancelToken = null;
        _downloadError = isCancelled ? '已取消下载' : '下载失败，请尝试切换加速镜像节点或使用浏览器下载';
      });
    }
  }

  Future<void> _openDownloaded() async {
    final path = _downloadedPath;
    if (path == null) return;
    final res = await AppUpdateService.instance.installOrOpenFile(path);
    if (!mounted) return;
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
      SnackBar(content: Text('已复制 ${asset.platform.label} 加速下载链接')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mirrorName = ReleaseMirror.describePrefix(AppSettings.instance.updateMirrorPrefix);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.teal.withAlpha(isDark ? 48 : 24),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.system_update_rounded, color: Colors.teal, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text('检查更新与加速下载', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
          ActionChip(
            avatar: const Icon(Icons.speed_rounded, size: 15),
            label: Text(mirrorName, style: const TextStyle(fontSize: 11)),
            onPressed: _downloadingAsset != null ? null : _pickMirror,
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(child: _buildBody(theme, isDark)),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton.icon(
          onPressed: _downloadingAsset != null ? null : _pickMirror,
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('镜像测速'),
        ),
        TextButton.icon(
          onPressed: (_checking || _downloadingAsset != null) ? null : _checkNow,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('重新检测'),
        ),
        FilledButton(
          onPressed: () {
            _cancelToken?.cancel('user_closed');
            Navigator.pop(context);
          },
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme, bool isDark) {
    if (_checking) {
      return const SizedBox(
        height: 170,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 14),
            Text('正在探测 Mowen559/seacloud 最新发版与多平台安装包...', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }
    if (_errorMsg != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            const Icon(Icons.cloud_off_rounded, size: 44, color: Colors.orange),
            const SizedBox(height: 10),
            Text(_errorMsg!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              onPressed: _pickMirror,
              icon: const Icon(Icons.speed_rounded, size: 16),
              label: const Text('测速并切换加速镜像'),
            ),
          ],
        ),
      );
    }
    final res = _checkResult;
    if (res == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildVersionBanner(theme, isDark, res),
        if (res.release.releaseNotes.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildReleaseNotes(theme, isDark, res.release.releaseNotes),
        ],
        if (_downloadingAsset != null || _downloadedPath != null || _downloadError != null) ...[
          const SizedBox(height: 12),
          _buildDownloadProgressCard(theme, isDark),
        ],
        const SizedBox(height: 14),
        Text(
          '全平台安装包 (${res.release.assets.length})',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: theme.colorScheme.primary),
        ),
        const SizedBox(height: 8),
        if (res.release.assets.isEmpty)
          const Text('当前 Release 暂未上传可识别的安装资产', style: TextStyle(fontSize: 12.5))
        else
          ...res.release.assets.map((a) => _buildAssetTile(theme, isDark, a, a == res.recommendedAsset)),
      ],
    );
  }

  Widget _buildVersionBanner(ThemeData theme, bool isDark, UpdateCheckResult res) {
    final badgeColor = res.hasUpdate ? Colors.teal : Colors.blueGrey;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: badgeColor.withAlpha(isDark ? 36 : 18),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: badgeColor.withAlpha(isDark ? 90 : 50)),
      ),
      child: Row(
        children: [
          Icon(res.hasUpdate ? Icons.new_releases_rounded : Icons.check_circle_outline, color: badgeColor, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  res.hasUpdate ? '发现新版本 ${res.release.tagName}' : '当前已是最新版 (${res.currentVersion})',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 3),
                Text(
                  '本机 ${res.currentVersion} (${res.currentPlatform.label}) · 检测通道: ${res.sourceChannel}',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              ],
            ),
          ),
          if (res.recommendedAsset != null && _downloadingAsset == null)
            FilledButton.icon(
              onPressed: () => _startDownload(res.recommendedAsset!),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('一键更新'),
            ),
        ],
      ),
    );
  }

  Widget _buildReleaseNotes(ThemeData theme, bool isDark, String notes) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 110),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(8) : Colors.black.withAlpha(6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        child: Text(notes, style: TextStyle(fontSize: 12, height: 1.45, color: theme.colorScheme.onSurface.withAlpha(200))),
      ),
    );
  }

  Widget _buildDownloadProgressCard(ThemeData theme, bool isDark) {
    final p = _progress;
    final done = _downloadedPath != null;
    final pct = p?.fraction != null ? '${(p!.fraction! * 100).toStringAsFixed(1)}%' : '';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withAlpha(isDark ? 30 : 14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.primary.withAlpha(60)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  done
                      ? '下载完成：$_downloadedPath'
                      : (_downloadError ?? '正在加速下载 ${_downloadingAsset?.name ?? ''} $pct'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_downloadingAsset != null)
                TextButton(
                  onPressed: () => _cancelToken?.cancel('user_cancelled'),
                  child: const Text('取消'),
                ),
            ],
          ),
          if (_downloadingAsset != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: p?.fraction),
            const SizedBox(height: 6),
            Text(
              '${ReleaseAsset.formatBytes(p?.receivedBytes ?? 0)} / ${ReleaseAsset.formatBytes(p?.totalBytes ?? 0)} · ${p?.formattedSpeed ?? ''}',
              style: TextStyle(fontSize: 11, color: theme.hintColor),
            ),
          ],
          if (done) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _openDownloaded,
                  icon: const Icon(Icons.install_mobile_rounded, size: 16),
                  label: const Text('安装 / 打开安装包'),
                ),
                OutlinedButton.icon(
                  onPressed: () => AppUpdateService.instance.revealInFolder(_downloadedPath!),
                  icon: const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('打开目录'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssetTile(ThemeData theme, bool isDark, ReleaseAsset asset, bool isRecommended) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(8) : Colors.black.withAlpha(5),
        borderRadius: BorderRadius.circular(10),
        border: isRecommended ? Border.all(color: Colors.teal.withAlpha(110)) : null,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: (isRecommended ? Colors.teal : theme.colorScheme.primary).withAlpha(24),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              asset.platform.label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: isRecommended ? Colors.teal : theme.colorScheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(asset.name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                Text(
                  '${asset.formattedSize}${asset.archHint != null ? ' · ${asset.archHint}' : ''}${isRecommended ? ' · 匹配本机' : ''}',
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '复制加速下载链接',
            icon: const Icon(Icons.copy_rounded, size: 17),
            onPressed: () => _copyAcceleratedLink(asset),
          ),
          IconButton(
            tooltip: '浏览器加速打开',
            icon: const Icon(Icons.open_in_browser_rounded, size: 18),
            onPressed: () => AppUpdateService.instance.openInBrowser(asset.downloadUrl),
          ),
          FilledButton.tonal(
            onPressed: _downloadingAsset != null ? null : () => _startDownload(asset),
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 32)),
            child: const Text('下载', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
