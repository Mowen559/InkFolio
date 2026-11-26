import 'package:flutter/material.dart';
import '../../../core/download/download_service.dart';
import '../../../core/player/danmaku/danmaku_local_cache.dart';
import '../../../core/util/cache_manager_service.dart';
import '../downloads_page.dart';

/// 存储占用、分品类清理与本地弹幕缓存明细弹窗
class CacheDetailDialog {
  CacheDetailDialog._();

  static Future<bool> show(
    BuildContext context, {
    required CacheReport? report,
    required VoidCallback onChanged,
    List<DanmakuCachedSummary>? initialEntries,
  }) async {
    final freshReport = report ?? await CacheManagerService.instance.getCacheReport();
    final entries = initialEntries ?? await DanmakuLocalCache.listEntries();
    if (!context.mounted) return false;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => _CacheDetailAlertDialog(
        report: freshReport,
        onChanged: onChanged,
        initialEntries: entries,
      ),
    );
    return result == true;
  }
}

class _CacheDetailAlertDialog extends StatefulWidget {
  final CacheReport report;
  final VoidCallback onChanged;
  final List<DanmakuCachedSummary> initialEntries;

  const _CacheDetailAlertDialog({
    required this.report,
    required this.onChanged,
    required this.initialEntries,
  });

  @override
  State<_CacheDetailAlertDialog> createState() => _CacheDetailAlertDialogState();
}

class _CacheDetailAlertDialogState extends State<_CacheDetailAlertDialog> {
  late CacheReport _report = widget.report;
  late List<DanmakuCachedSummary> _danmakuEntries = widget.initialEntries;
  bool _busy = false;

  Future<void> _reload() async {
    setState(() => _busy = true);
    final nextReport = await CacheManagerService.instance.getCacheReport();
    final nextDm = await DanmakuLocalCache.listEntries();
    widget.onChanged();
    if (mounted) {
      setState(() {
        _report = nextReport;
        _danmakuEntries = nextDm;
        _busy = false;
      });
    }
  }

  Future<void> _runClean(Future<void> Function() task) async {
    setState(() => _busy = true);
    await task();
    await _reload();
  }

  Widget _cleanRow(String label, String metric, VoidCallback? onClean) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text('• $label：$metric', style: const TextStyle(fontSize: 13))),
          if (onClean != null)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: _busy ? null : onClean,
              child: const Text('清理', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dlMap = _report.downloadsByType;

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.cleaning_services_rounded, color: Colors.orange),
          SizedBox(width: 8),
          Text('存储占用与分项清理'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('一、临时与加速缓存（可安全随时清理）：', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
              const SizedBox(height: 4),
              _cleanRow('图片缓存', _report.formattedImageCache, _report.imageCacheBytes > 0 ? () => _runClean(CacheManagerService.instance.clearImageCache) : null),
              _cleanRow('规则/沙箱缓存', '${_report.ruleCacheEntries} 条快照 + ${_report.formattedSandboxCache}', (_report.ruleCacheEntries > 0 || _report.sandboxCacheBytes > 0) ? () => _runClean(CacheManagerService.instance.clearRuleAndSandboxCache) : null),
              _cleanRow('弹幕缓存', '${_danmakuEntries.length} 集 (${_report.formattedDanmakuCache})', _danmakuEntries.isNotEmpty ? () => _runClean(CacheManagerService.instance.clearDanmakuCache) : null),
              _cleanRow('其它临时分片', _report.formattedTempFiles, _report.tempFilesBytes > 0 ? () => _runClean(CacheManagerService.instance.clearTempFiles) : null),
              const Divider(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('二、离线下载库（总计 ${_report.formattedDownloadTotal}）：', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () {
                      Navigator.of(context).pop(false);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
                    },
                    child: const Text('去管理'),
                  ),
                ],
              ),
              for (final type in [
                DownloadMediaType.video,
                DownloadMediaType.music,
                DownloadMediaType.audiobook,
                DownloadMediaType.novel,
                DownloadMediaType.image,
              ])
                _cleanRow(
                  '${type.label}离线',
                  '${dlMap[type]?.count ?? 0} 项 (${CacheManagerService.formatBytes(dlMap[type]?.bytes ?? 0)})',
                  (dlMap[type]?.count ?? 0) > 0
                      ? () => _runClean(() => CacheManagerService.instance.clearDownloadsByType(type))
                      : null,
                ),
              if (_danmakuEntries.isNotEmpty) ...[
                const Divider(height: 16),
                Text('最近缓存弹幕（30分钟内免重复获取）：', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 140),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _danmakuEntries.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final e = _danmakuEntries[idx];
                      final title = e.episodeTitle.isNotEmpty ? '${e.seriesTitle} · ${e.episodeTitle}' : e.seriesTitle;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                        subtitle: Text('${e.itemCount}条 · ${CacheManagerService.formatBytes(e.sizeBytes)} · ${e.isExpired ? '已过期' : '剩${e.remainingMinutes}分'}', style: const TextStyle(fontSize: 11)),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 17),
                          onPressed: _busy ? null : () => _runClean(() => DanmakuLocalCache.deleteEntry(e.fileName)),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                '注：“清理全部临时缓存”绝不会删掉您主动离线下载的视频、音乐、听书、小说或图片。',
                style: TextStyle(fontSize: 11.5, color: Colors.green),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('关闭')),
        FilledButton(onPressed: _busy ? null : () => Navigator.of(context).pop(true), child: const Text('清理全部临时缓存')),
      ],
    );
  }
}
