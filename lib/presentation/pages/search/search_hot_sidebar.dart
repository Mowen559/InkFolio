import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';

/// 宽屏搜索页右侧「热门搜索」伴随榜单（纯数据驱动：仅融合本地历史与已导入发现插件供词，零硬编码剧名）
class SearchHotSidebar extends StatelessWidget {
  final List<String> keywords;
  final String activeKeyword;
  final ValueChanged<String> onSelectKeyword;

  const SearchHotSidebar({
    super.key,
    required this.keywords,
    required this.activeKeyword,
    required this.onSelectKeyword,
  });

  static List<String> buildMergedKeywords(
    List<String> historyKeywords, {
    List<String> pluginKeywords = const [],
  }) {
    final merged = <String>[];
    final seen = <String>{};
    for (final kw in [...historyKeywords, ...pluginKeywords]) {
      final clean = kw.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      merged.add(clean);
      if (merged.length >= 10) break;
    }
    return merged;
  }

  @override
  Widget build(BuildContext context) {
    if (keywords.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return Container(
      width: 256,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.28) : theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.local_fire_department_rounded, size: 17, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                '热门搜索',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < keywords.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: TvFocusable(
                scaleMultiplier: isTv ? 1.03 : 1.01,
                borderRadius: BorderRadius.circular(10),
                showFocusBorder: false,
                onTap: () => onSelectKeyword(keywords[i]),
                builder: (_, isFocused) {
                  final active = keywords[i] == activeKeyword.trim();
                  final rankColor = i == 0
                      ? const Color(0xFFEF4444)
                      : i == 1
                          ? const Color(0xFFF97316)
                          : i == 2
                              ? const Color(0xFFF59E0B)
                              : theme.hintColor;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
                    decoration: BoxDecoration(
                      color: isFocused
                          ? theme.colorScheme.primary.withOpacity(isDark ? 0.25 : 0.12)
                          : (active ? theme.colorScheme.primary.withOpacity(0.08) : Colors.transparent),
                      borderRadius: BorderRadius.circular(10),
                      border: isFocused
                          ? Border.all(color: theme.colorScheme.primary, width: 1.4)
                          : null,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 22,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: i < 3 ? FontWeight.w800 : FontWeight.w600,
                              color: rankColor,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            keywords[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: (active || isFocused) ? FontWeight.w700 : FontWeight.w500,
                              color: active ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
