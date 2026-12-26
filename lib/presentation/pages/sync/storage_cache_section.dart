import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/logging/error_log_export_service.dart';
import '../../../core/logging/error_log_service.dart';
import '../../../core/util/cache_manager_service.dart';
import '../../components/tv_focusable_card.dart';

/// 设置页「存储与缓存管理」统一分组卡片
///
/// 采用现代分组容器 + 细线分隔 + 右侧轻量数值/后缀标签，彻底消除旧版
/// 四张松散白卡、刺眼带框大胶囊挤压标题截断与副标题溢出 `...` 的视觉问题。
class StorageCacheSection extends StatelessWidget {
  final CacheReport? cacheReport;
  final bool isScanningCache;
  final bool isClearingCache;
  final VoidCallback onImportBackup;
  final VoidCallback onExportBackup;
  final VoidCallback onManageCache;
  final VoidCallback onOpenDownloads;
  final String? downloadSettingsSummary;
  final VoidCallback? onOpenDownloadSettings;

  const StorageCacheSection({
    super.key,
    required this.cacheReport,
    required this.isScanningCache,
    required this.isClearingCache,
    required this.onImportBackup,
    required this.onExportBackup,
    required this.onManageCache,
    required this.onOpenDownloads,
    this.downloadSettingsSummary,
    this.onOpenDownloadSettings,
  });

  String _buildCacheSummary() {
    if (isClearingCache) return '正在安全清理临时缓存...';
    if (isScanningCache) return '正在计算图片视频、规则快照与沙箱占用...';
    final r = cacheReport;
    if (r == null) return '图片视频、规则快照、弹幕与沙箱临时占用';
    final parts = <String>[
      '图片视频 ${r.formattedImageCache}',
      if (r.ruleCacheEntries > 0) '快照 ${r.ruleCacheEntries} 条',
      if (r.danmakuCacheBytes > 0) '弹幕 ${r.formattedDanmakuCache}',
      if (r.sandboxCacheBytes > 0) '沙箱 ${r.formattedSandboxCache}',
    ];
    if (parts.length == 1) {
      parts.add('沙箱 ${r.formattedSandboxCache}');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    final report = cacheReport;
    final cacheTrailing = isClearingCache
        ? '清理中'
        : (isScanningCache ? '扫描中' : (report?.formattedTotal ?? '0 B'));
    final hasCacheData = report != null && report.totalBytes > 0;
    final downloadTrailing = report == null || report.downloadTotalCount == 0
        ? '全部品类'
        : '${report.downloadTotalCount} 项 · ${report.formattedDownloadTotal}';

    final items = <_StorageRowSpec>[
      _StorageRowSpec(
        icon: Icons.folder_zip_outlined,
        tint: Colors.green.shade700,
        title: '备份与规则包导入',
        subtitle: '支持 .dcbackup 及 .hkzip / .zip / .db 离线迁移',
        trailingText: '导入',
        onTap: onImportBackup,
      ),
      _StorageRowSpec(
        icon: Icons.archive_outlined,
        tint: Colors.teal.shade700,
        title: '全量备份导出',
        subtitle: '将规则、历史、收藏与沙箱打包为 .dcbackup 无损互导',
        trailingText: '.dcbackup',
        onTap: onExportBackup,
      ),
      _StorageRowSpec(
        icon: Icons.cleaning_services_rounded,
        tint: Colors.amber.shade800,
        title: '存储占用与清理',
        subtitle: _buildCacheSummary(),
        trailingText: cacheTrailing,
        emphasizeTrailing: hasCacheData,
        onTap: isClearingCache ? null : onManageCache,
      ),
      _StorageRowSpec(
        icon: Icons.folder_special_rounded,
        tint: cs.primary,
        title: '离线下载与媒体库',
        subtitle: '集中管理、边下边播与清理已下载的音视频与图文',
        trailingText: downloadTrailing,
        onTap: onOpenDownloads,
      ),
      if (onOpenDownloadSettings != null)
        _StorageRowSpec(
          icon: Icons.tune_rounded,
          tint: Colors.indigo,
          title: '下载管理与并发控制',
          subtitle: '调节同时下载任务上限（1~5）与单任务 HLS 切片线程（1~8）',
          trailingText: downloadSettingsSummary ?? '2任务 · 3线程',
          onTap: onOpenDownloadSettings,
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: cs.outlineVariant.withOpacity(isDark ? 0.28 : 0.45),
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            _StorageActionRow(spec: items[i], isTv: isTv, isDark: isDark),
            Divider(
              height: 1,
              thickness: 0.6,
              indent: isTv ? 72 : 64,
              endIndent: 16,
              color: cs.outlineVariant.withOpacity(isDark ? 0.22 : 0.35),
            ),
          ],
          _ErrorLogStorageRow(isTv: isTv, isDark: isDark),
        ],
      ),
    );
  }
}

class _StorageRowSpec {
  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final String trailingText;
  final bool emphasizeTrailing;
  final VoidCallback? onTap;

  const _StorageRowSpec({
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.trailingText,
    this.emphasizeTrailing = false,
    required this.onTap,
  });
}

class _StorageActionRow extends StatelessWidget {
  final _StorageRowSpec spec;
  final bool isTv;
  final bool isDark;

  const _StorageActionRow({
    required this.spec,
    required this.isTv,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return TvFocusable(
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: isTv ? 1.015 : 1.0,
      showFocusShadow: false,
      onTap: spec.onTap,
      builder: (context, isFocused) {
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 18 : 14,
            vertical: isTv ? 14 : 12,
          ),
          decoration: BoxDecoration(
            color: isFocused
                ? (isDark ? cs.primary.withAlpha(45) : cs.primaryContainer.withAlpha(120))
                : Colors.transparent,
            border: isFocused
                ? Border.all(color: cs.primary, width: isTv ? 2.5 : 1.5)
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(
                width: isTv ? 44 : 40,
                height: isTv ? 44 : 40,
                decoration: BoxDecoration(
                  color: spec.tint.withOpacity(isFocused ? 0.2 : 0.11),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(spec.icon, color: spec.tint, size: isTv ? 23 : 20),
              ),
              SizedBox(width: isTv ? 14 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      spec.title,
                      style: TextStyle(
                        fontSize: isTv ? 16 : 14.5,
                        fontWeight: FontWeight.w600,
                        color: isFocused ? (isDark ? Colors.white : cs.primary) : cs.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      spec.subtitle,
                      style: TextStyle(
                        fontSize: isTv ? 12.5 : 12,
                        height: 1.32,
                        color: cs.onSurface.withOpacity(isFocused ? 0.78 : 0.58),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 104),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: spec.emphasizeTrailing
                        ? spec.tint.withOpacity(0.13)
                        : cs.surfaceContainerHighest.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    spec.trailingText,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: spec.emphasizeTrailing ? FontWeight.w700 : FontWeight.w600,
                      color: spec.emphasizeTrailing ? spec.tint : cs.onSurface.withOpacity(0.68),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: isTv ? 22 : 19,
                color: isFocused ? cs.primary : cs.onSurface.withOpacity(0.38),
              ),
            ],
          ),
        );
      },
    );
  }
}

enum _ErrorLogAction { export, clear }

class _ErrorLogStorageRow extends StatefulWidget {
  final bool isTv;
  final bool isDark;
  const _ErrorLogStorageRow({required this.isTv, required this.isDark});

  @override
  State<_ErrorLogStorageRow> createState() => _ErrorLogStorageRowState();
}

class _ErrorLogStorageRowState extends State<_ErrorLogStorageRow> {
  ErrorLogStats _stats = const ErrorLogStats(logDir: '', fileCount: 0, totalBytes: 0);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await ErrorLogService.instance.getStats();
    if (mounted) setState(() => _stats = s);
  }

  Future<_ErrorLogAction?> _showActions() {
    return showDialog<_ErrorLogAction>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('错误日志操作'),
        content: Text(
          _stats.logDir.isEmpty
              ? '当前共 ${_stats.fileCount} 个文件（${_stats.formattedSize}）。请选择导出，或确认清理全部本地错误日志（清理后无法恢复）。'
              : '日志目录：${_stats.logDir}\n当前共 ${_stats.fileCount} 个文件（${_stats.formattedSize}）。请选择导出，或确认清理全部本地错误日志（清理后无法恢复）。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(_ErrorLogAction.export),
            child: const Text('导出日志'),
          ),
          FilledButton(
            onPressed: _stats.fileCount == 0
                ? null
                : () => Navigator.of(ctx).pop(_ErrorLogAction.clear),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            child: const Text('立即清理'),
          ),
        ],
      ),
    );
  }

  Future<void> _openActions() async {
    await _load();
    if (!mounted) return;
    final action = await _showActions();
    if (action == null || !mounted) return;
    if (action == _ErrorLogAction.clear) {
      await _clearLogs();
    } else {
      await _exportLogs();
    }
  }

  Future<void> _clearLogs() async {
    setState(() => _busy = true);
    try {
      final res = await ErrorLogService.instance.clearLogs();
      await _load();
      if (!mounted) return;
      _showMessage('已清理 ${res.count} 个错误日志文件');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportLogs() async {
    setState(() => _busy = true);
    try {
      final bundle = await ErrorLogExportService.instance.buildBundle();
      if (!mounted) return;
      if (bundle == null) {
        _showMessage('暂无可导出的错误日志');
        return;
      }

      final savedPath = await _saveBundle(bundle);
      if (!mounted) return;
      _showMessage(savedPath == null
          ? '已取消导出错误日志'
          : '已导出 ${bundle.fileCount} 个错误日志文件（${_formatBytes(bundle.byteSize)}）');
    } catch (_) {
      if (mounted) _showMessage('导出失败，请检查保存位置后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _saveBundle(ErrorLogExportBundle bundle) async {
    const dialogTitle = '导出客户端错误日志';
    const allowedExtensions = ['txt'];
    if (Platform.isAndroid || Platform.isIOS) {
      final savedPath = await FilePicker.saveFile(
        dialogTitle: dialogTitle,
        fileName: bundle.fileName,
        type: FileType.custom,
        allowedExtensions: allowedExtensions,
        bytes: bundle.bytes,
      );
      return savedPath == null || savedPath.trim().isEmpty ? null : savedPath;
    }

    final pickedPath = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: bundle.fileName,
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
    );
    if (pickedPath == null || pickedPath.trim().isEmpty) return null;
    final targetPath = pickedPath.toLowerCase().endsWith('.txt')
        ? pickedPath
        : '$pickedPath.txt';
    await File(targetPath).writeAsBytes(bundle.bytes, flush: true);
    return targetPath;
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final sub = _stats.logDir.isEmpty
        ? '按天独立记录错误日志（保留 7 天）'
        : '按天记录错误（保留 7 天）：${_stats.fileCount} 个文件 · ${_stats.logDir}';
    return _StorageActionRow(
      spec: _StorageRowSpec(
        icon: Icons.bug_report_outlined,
        tint: Colors.red.shade600,
        title: '错误日志导出与清理',
        subtitle: sub,
        trailingText: _busy ? '处理中' : _stats.formattedSize,
        emphasizeTrailing: _stats.fileCount > 0,
        onTap: _busy ? null : _openActions,
      ),
      isTv: widget.isTv,
      isDark: widget.isDark,
    );
  }
}
