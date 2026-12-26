import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/app_device_info_service.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/updater/changelog_parser.dart';

/// 更新日志弹窗：默认仅展示最新一版，点击「查看更多」可按版本或按周切换浏览
class PostUpdateChangelogDialog extends StatefulWidget {
  final String clientVersion;
  final List<ChangelogWeek> weeks;

  const PostUpdateChangelogDialog({
    super.key,
    required this.clientVersion,
    required this.weeks,
  });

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
  bool _showHistory = false;
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final cs = theme.colorScheme;
    final sections = widget.weeks;
    final safeIdx = _selectedIndex.clamp(0, sections.length - 1);
    final active = sections[safeIdx];
    final hasMore = sections.length > 1;
    final versionSections = sections.where((s) => s.isVersion).toList();
    final weekSections = sections.where((s) => !s.isVersion).toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(theme, cs, isDark, isTv, active, isLatest: safeIdx == 0),
            if (_showHistory && hasMore)
              _buildSelectorBar(theme, cs, isDark, sections, versionSections, weekSections, safeIdx),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int i = 0; i < active.days.length; i++) ...[
                      if (i > 0) const SizedBox(height: 12),
                      _buildSectionCard(theme, cs, isDark, active.days[i]),
                    ],
                  ],
                ),
              ),
            ),
            _buildFooter(cs, hasMore),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
    bool isTv,
    ChangelogWeek active, {
    required bool isLatest,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            cs.primary.withAlpha(isDark ? 64 : 26),
            cs.primary.withAlpha(isDark ? 20 : 8),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border(bottom: BorderSide(color: theme.dividerColor.withAlpha(45))),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: cs.primary.withAlpha(isDark ? 80 : 32),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        active.isVersion ? active.versionTag : '更新日志',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: isTv ? 20 : 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (isLatest) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '最新',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: cs.onPrimary),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  active.dateHint.isNotEmpty
                      ? '${active.dateHint}${widget.clientVersion.isNotEmpty ? ' · 当前 ${widget.clientVersion}' : ''}'
                      : (widget.clientVersion.isNotEmpty
                          ? '当前版本 ${widget.clientVersion}'
                          : active.weekLabel),
                  style: TextStyle(fontSize: 12, color: cs.onSurface.withAlpha(165)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectorBar(
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
    List<ChangelogWeek> all,
    List<ChangelogWeek> versions,
    List<ChangelogWeek> weeks,
    int activeIdx,
  ) {
    Widget chipRow(String label, List<ChangelogWeek> group) {
      if (group.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cs.onSurface.withAlpha(140)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final item in group) ...[
                      Builder(builder: (_) {
                        final idx = all.indexOf(item);
                        final selected = idx == activeIdx;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(item.shortSelectorLabel, style: const TextStyle(fontSize: 12)),
                            selected: selected,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            side: BorderSide(color: selected ? cs.primary : theme.dividerColor.withAlpha(65)),
                            onSelected: (_) => setState(() => _selectedIndex = idx),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(6) : cs.surfaceContainerHighest.withAlpha(90),
        border: Border(bottom: BorderSide(color: theme.dividerColor.withAlpha(40))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (versions.isNotEmpty) chipRow('版本', versions),
          if (weeks.isNotEmpty) chipRow('按周', weeks),
        ],
      ),
    );
  }

  Widget _buildSectionCard(ThemeData theme, ColorScheme cs, bool isDark, ChangelogDay day) {
    final badgeColor = _accentForLabel(cs, day.dateLabel);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(8) : cs.surfaceContainerHighest.withAlpha(65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor.withAlpha(45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withAlpha(isDark ? 55 : 28),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              day.dateLabel,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: badgeColor),
            ),
          ),
          const SizedBox(height: 8),
          for (final entry in day.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.only(top: 7, right: 8),
                    decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(fontSize: 13, height: 1.4, color: cs.onSurface.withAlpha(225)),
                        children: [
                          if (entry.title.isNotEmpty)
                            TextSpan(text: '${entry.title}：', style: const TextStyle(fontWeight: FontWeight.w700)),
                          TextSpan(text: entry.summary),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFooter(ColorScheme cs, bool hasMore) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 16, 12),
      child: Row(
        children: [
          if (hasMore)
            TextButton.icon(
              onPressed: () => setState(() => _showHistory = !_showHistory),
              icon: Icon(
                _showHistory ? Icons.expand_less_rounded : Icons.history_rounded,
                size: 18,
              ),
              label: Text(_showHistory ? '收起历史' : '查看更多'),
            ),
          const Spacer(),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  Color _accentForLabel(ColorScheme cs, String label) {
    if (label.contains('新增')) return cs.primary;
    if (label.contains('优化')) return cs.tertiary;
    if (label.contains('修复')) return cs.error;
    return cs.secondary;
  }
}
