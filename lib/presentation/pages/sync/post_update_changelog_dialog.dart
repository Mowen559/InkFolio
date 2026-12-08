import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/app_device_info_service.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/updater/changelog_parser.dart';

/// 版本更新日志展示弹窗：默认展开最新一周大周期，按天小周期简明呈现
class PostUpdateChangelogDialog extends StatefulWidget {
  final String clientVersion;
  final List<ChangelogWeek> weeks;

  const PostUpdateChangelogDialog({
    super.key,
    required this.clientVersion,
    required this.weeks,
  });

  /// 从内置 `assets/CHANGELOG.md` 加载并展示更新日志
  static Future<void> show(
    BuildContext context, {
    String? clientVersion,
    List<ChangelogWeek>? weeks,
    bool barrierDismissible = true,
  }) async {
    final resolvedVersion = clientVersion ??
        (await AppDeviceInfoService.instance.getDeviceInfo()).clientVersion;
    var resolvedWeeks = weeks;
    if (resolvedWeeks == null) {
      try {
        final raw = await rootBundle.loadString(ChangelogParser.assetPath);
        resolvedWeeks = ChangelogParser.parse(raw);
      } catch (_) {
        resolvedWeeks = const <ChangelogWeek>[];
      }
    }
    if (!context.mounted || resolvedWeeks.isEmpty) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (_) => PostUpdateChangelogDialog(
        clientVersion: resolvedVersion,
        weeks: resolvedWeeks!,
      ),
    );
  }

  @override
  State<PostUpdateChangelogDialog> createState() =>
      _PostUpdateChangelogDialogState();
}

class _PostUpdateChangelogDialogState extends State<PostUpdateChangelogDialog> {
  final Set<int> _expandedHistory = <int>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final latestWeek = widget.weeks.first;
    final olderWeeks = widget.weeks.length > 1
        ? widget.weeks.sublist(1)
        : const <ChangelogWeek>[];

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(isDark ? 55 : 25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.new_releases_rounded,
              color: theme.colorScheme.primary,
              size: isTv ? 24 : 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '版本更新日志',
                  style: TextStyle(
                    fontSize: isTv ? 20 : 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (widget.clientVersion.isNotEmpty)
                  Text(
                    '当前版本 ${widget.clientVersion}',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.62,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildWeekCard(
                  theme,
                  isDark,
                  latestWeek,
                  isLatest: true,
                ),
                if (olderWeeks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (int i = 0; i < olderWeeks.length; i++)
                    _buildOlderWeekTile(theme, isDark, olderWeeks[i], i),
                ],
              ],
            ),
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('我知道了'),
        ),
      ],
    );
  }

  Widget _buildWeekCard(
    ThemeData theme,
    bool isDark,
    ChangelogWeek week, {
    required bool isLatest,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isLatest
            ? theme.colorScheme.primary.withAlpha(isDark ? 28 : 14)
            : (isDark ? Colors.white.withAlpha(10) : Colors.grey.withAlpha(16)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isLatest
              ? theme.colorScheme.primary.withAlpha(isDark ? 90 : 50)
              : theme.dividerColor.withAlpha(60),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (isLatest) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '本周',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  week.weekLabel,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (int d = 0; d < week.days.length; d++) ...[
            if (d > 0) const SizedBox(height: 10),
            _buildDaySection(theme, isDark, week.days[d]),
          ],
        ],
      ),
    );
  }

  Widget _buildDaySection(ThemeData theme, bool isDark, ChangelogDay day) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: isDark ? Colors.white12 : Colors.black.withAlpha(14),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            day.dateLabel,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurface.withAlpha(210),
            ),
          ),
        ),
        const SizedBox(height: 6),
        for (final entry in day.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• ',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: theme.colorScheme.onSurface.withAlpha(225),
                      ),
                      children: [
                        if (entry.title.isNotEmpty)
                          TextSpan(
                            text: '${entry.title}：',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        TextSpan(text: entry.summary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildOlderWeekTile(
    ThemeData theme,
    bool isDark,
    ChangelogWeek week,
    int index,
  ) {
    final expanded = _expandedHistory.contains(index);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(8) : Colors.grey.withAlpha(12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withAlpha(50)),
      ),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: expanded,
          onExpansionChanged: (v) {
            setState(() {
              if (v) {
                _expandedHistory.add(index);
              } else {
                _expandedHistory.remove(index);
              }
            });
          },
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          title: Text(
            week.weekLabel,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          children: [
            for (int d = 0; d < week.days.length; d++) ...[
              if (d > 0) const SizedBox(height: 10),
              _buildDaySection(theme, isDark, week.days[d]),
            ],
          ],
        ),
      ),
    );
  }
}
