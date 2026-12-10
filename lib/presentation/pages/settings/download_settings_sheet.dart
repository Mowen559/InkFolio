import 'package:flutter/material.dart';
import '../../../core/config/download_preferences.dart';
import '../../../core/download/download_hls_merger.dart';

/// 下载管理与并发控制底部面板（统一调节同时下载任务数、HLS 切片线程数与自动合片策略）
class DownloadSettingsSheet extends StatefulWidget {
  const DownloadSettingsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const DownloadSettingsSheet(),
    );
  }

  @override
  State<DownloadSettingsSheet> createState() => _DownloadSettingsSheetState();
}

class _DownloadSettingsSheetState extends State<DownloadSettingsSheet> {
  bool _mergeHlsToVideo = true;

  @override
  void initState() {
    super.initState();
    DownloadPreferences.instance.addListener(_onPrefsChanged);
    _loadMergePref();
  }

  @override
  void dispose() {
    DownloadPreferences.instance.removeListener(_onPrefsChanged);
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMergePref() async {
    final enabled = await DownloadHlsMerger.isMergeEnabled();
    if (mounted) setState(() => _mergeHlsToVideo = enabled);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final prefs = DownloadPreferences.instance;
    final maxTasks = prefs.maxConcurrentTasks;
    final hlsThreads = prefs.hlsSegmentThreads;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, color: cs.primary, size: 22),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    '下载管理与并发控制',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    await prefs.resetToDefaults();
                    await DownloadHlsMerger.setMergeEnabled(true);
                    if (mounted) setState(() => _mergeHlsToVideo = true);
                  },
                  child: const Text('恢复默认'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '合理限制并发可避免批量缓存时闪存读写与手机发热卡顿（推荐：2 任务 / 3 线程）',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 16),
            _buildChipSelector(
              theme: theme,
              title: '同时下载任务数',
              subtitle: '超出上限的剧集将在队列等待，完成后自动递补',
              badge: '$maxTasks 个任务',
              options: const [1, 2, 3, 4, 5],
              recommended: DownloadPreferences.defaultMaxConcurrentTasks,
              selected: maxTasks,
              unitLabel: '个',
              onSelected: (v) => prefs.setMaxConcurrentTasks(v),
            ),
            const SizedBox(height: 16),
            _buildChipSelector(
              theme: theme,
              title: '单任务 HLS 切片并发线程数',
              subtitle: 'M3U8 视频分片拉取线程数；过高易触发限流或闪存卡顿',
              badge: '$hlsThreads 线程',
              options: const [1, 2, 3, 4, 5, 6, 8],
              recommended: DownloadPreferences.defaultHlsSegmentThreads,
              selected: hlsThreads,
              unitLabel: '线程',
              onSelected: (v) => prefs.setHlsSegmentThreads(v),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withAlpha(75),
                borderRadius: BorderRadius.circular(14),
              ),
              child: SwitchListTile(
                title: const Text(
                  'M3U8 缓存完成后自动合并为单视频',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '关闭则保留本地 M3U8 索引与切片，合片在后台线程执行',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
                value: _mergeHlsToVideo,
                onChanged: (val) async {
                  await DownloadHlsMerger.setMergeEnabled(val);
                  if (mounted) setState(() => _mergeHlsToVideo = val);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChipSelector({
    required ThemeData theme,
    required String title,
    required String subtitle,
    required String badge,
    required List<int> options,
    required int recommended,
    required int selected,
    required String unitLabel,
    required ValueChanged<int> onSelected,
  }) {
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withAlpha(75),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.primary.withAlpha(28),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final opt in options)
                ChoiceChip(
                  label: Text(
                    opt == recommended ? '$opt$unitLabel (推荐)' : '$opt$unitLabel',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: selected == opt,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onSelected(opt),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
