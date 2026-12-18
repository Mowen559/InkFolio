import 'package:flutter/material.dart';
import '../../../core/updater/app_update_service.dart';
import '../../../core/updater/release_models.dart';

/// 更新弹窗核心版本状态卡
class UpdateVersionCard extends StatelessWidget {
  final UpdateCheckResult result;
  final bool isDownloading;
  final ValueChanged<ReleaseAsset> onDownload;

  const UpdateVersionCard({
    super.key,
    required this.result,
    required this.isDownloading,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = result.hasUpdate ? Colors.teal : theme.colorScheme.primary;
    final rec = result.recommendedAsset;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(8) : Colors.black.withAlpha(6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(
            result.hasUpdate ? Icons.new_releases_rounded : Icons.check_circle_rounded,
            color: accent,
            size: 34,
          ),
          const SizedBox(height: 8),
          Text(
            result.hasUpdate ? '发现新版本 ${result.release.tagName}' : '当前已是最新版',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            '${result.currentVersion} · ${result.currentPlatform.label}',
            style: TextStyle(fontSize: 12, color: theme.hintColor),
          ),
          if (rec != null && !isDownloading) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: result.hasUpdate
                  ? FilledButton.icon(
                      onPressed: () => onDownload(rec),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: Text('立即更新 (${rec.formattedSize})'),
                    )
                  : FilledButton.tonalIcon(
                      onPressed: () => onDownload(rec),
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text('重新下载安装包 (${rec.formattedSize})'),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 极简可折叠分组卡片（用于更新说明、全平台安装包）
class UpdateToggleSection extends StatelessWidget {
  final String title;
  final bool expanded;
  final VoidCallback onTap;
  final Widget child;

  const UpdateToggleSection({
    super.key,
    required this.title,
    required this.expanded,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(6) : Colors.black.withAlpha(4),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  Icon(
                    expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: theme.hintColor,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: child),
        ],
      ),
    );
  }
}

/// 下载进度与完成安装卡片
class UpdateDownloadProgressCard extends StatelessWidget {
  final bool isDownloading;
  final DownloadProgress? progress;
  final String? downloadedPath;
  final String? downloadError;
  final String? externalInstallNotice;
  final VoidCallback onCancel;
  final VoidCallback onOpenFile;
  final VoidCallback onRevealFolder;
  final VoidCallback? onCopyLink;

  const UpdateDownloadProgressCard({
    super.key,
    required this.isDownloading,
    required this.progress,
    required this.downloadedPath,
    required this.downloadError,
    this.externalInstallNotice,
    required this.onCancel,
    required this.onOpenFile,
    required this.onRevealFolder,
    this.onCopyLink,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final done = downloadedPath != null;
    final pct = progress?.fraction != null ? ' ${(progress!.fraction! * 100).toStringAsFixed(0)}%' : '';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withAlpha(isDark ? 26 : 12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  done ? '下载完成' : (downloadError ?? '正在下载$pct'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              if (isDownloading)
                TextButton(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(minimumSize: Size.zero, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
                  child: const Text('取消', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          if (isDownloading) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress?.fraction),
            const SizedBox(height: 6),
            Text(
              '${ReleaseAsset.formatBytes(progress?.receivedBytes ?? 0)} / ${ReleaseAsset.formatBytes(progress?.totalBytes ?? 0)} · ${progress?.formattedSpeed ?? ''}',
              style: TextStyle(fontSize: 11, color: theme.hintColor),
            ),
          ],
          if (done) ...[
            if (externalInstallNotice != null) ...[
              const SizedBox(height: 6),
              Text(
                externalInstallNotice!,
                style: TextStyle(fontSize: 11.5, height: 1.4, color: theme.colorScheme.secondary),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                if (externalInstallNotice == null)
                  Expanded(child: FilledButton(onPressed: onOpenFile, child: const Text('安装 / 打开')))
                else if (onCopyLink != null)
                  Expanded(child: FilledButton.tonal(onPressed: onCopyLink, child: const Text('复制加速链接'))),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: onRevealFolder, child: const Text('打开目录')),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 单个平台安装包极简行
class UpdateAssetRow extends StatelessWidget {
  final ReleaseAsset asset;
  final bool isRecommended;
  final bool disableDownload;
  final VoidCallback onDownload;
  final VoidCallback onCopyLink;
  final VoidCallback onOpenBrowser;

  const UpdateAssetRow({
    super.key,
    required this.asset,
    required this.isRecommended,
    required this.disableDownload,
    required this.onDownload,
    required this.onCopyLink,
    required this.onOpenBrowser,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      asset.platform.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isRecommended ? Colors.teal : theme.colorScheme.onSurface,
                      ),
                    ),
                    if (isRecommended) ...[
                      const SizedBox(width: 6),
                      Text('当前设备', style: TextStyle(fontSize: 11, color: Colors.teal.shade600)),
                    ],
                  ],
                ),
                Text(
                  '${asset.formattedSize}${asset.archHint != null ? ' · ${asset.archHint}' : ''}',
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: disableDownload ? null : onDownload,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('下载', style: TextStyle(fontSize: 12.5)),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_vert_rounded, size: 18, color: theme.hintColor),
            onSelected: (act) {
              if (act == 'copy') onCopyLink();
              if (act == 'browser') onOpenBrowser();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'copy', child: Text('复制加速链接')),
              PopupMenuItem(value: 'browser', child: Text('浏览器打开')),
            ],
          ),
        ],
      ),
    );
  }
}
