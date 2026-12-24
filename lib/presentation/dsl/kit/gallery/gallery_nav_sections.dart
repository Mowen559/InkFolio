import 'package:flutter/material.dart';
import '../../../theme/deep_ui_primitives.dart';
import '../../../theme/deep_ui_tokens.dart';
import '../dsl_kit_nav_layout.dart';

/// 导航与筛选组：分类条 / 导航与框架。
class GalleryNavSections extends StatefulWidget {
  final String categoryId;
  final DeepUiTokens tokens;

  const GalleryNavSections({
    super.key,
    required this.categoryId,
    required this.tokens,
  });

  @override
  State<GalleryNavSections> createState() => _GalleryNavSectionsState();
}

class _GalleryNavSectionsState extends State<GalleryNavSections> {
  String _genre = '全部';
  String _year = '2026';
  int _step = 1;
  int _navIdx = 0;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    if (widget.categoryId == 'filter-bar') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _chipRow(t, '题材', const ['全部', '科幻', '悬疑', '动画', '纪录'], _genre, (v) => setState(() => _genre = v)),
          const SizedBox(height: 10),
          _chipRow(t, '年份', const ['2026', '2025', '2024', '更早'], _year, (v) => setState(() => _year = v)),
        ],
      );
    }

    const navItems = [
      (Icons.home_outlined, '首页'),
      (Icons.explore_outlined, '发现'),
      (Icons.favorite_outline_rounded, '收藏'),
      (Icons.settings_outlined, '设置'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DslKitBreadcrumb(
          items: const [
            (label: '首页', value: 'home'),
            (label: '组件库', value: 'kit'),
            (label: '导航与框架', value: 'nav'),
          ],
          onTap: (_, __) {},
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: t.surfaceSubtle,
            borderRadius: BorderRadius.circular(t.radiusCard),
            border: Border.all(color: t.borderSubtle, width: 0.8),
          ),
          child: Row(
            children: [
              for (var i = 0; i < navItems.length; i++)
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(t.radiusMd),
                    onTap: () => setState(() => _navIdx = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _navIdx == i ? t.accentSoft : Colors.transparent,
                        borderRadius: BorderRadius.circular(t.radiusMd),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(navItems[i].$1, size: 18, color: _navIdx == i ? t.accent : t.textMuted),
                          const SizedBox(height: 2),
                          Text(
                            navItems[i].$2,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: _navIdx == i ? FontWeight.w700 : FontWeight.w500,
                              color: _navIdx == i ? t.accent : t.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        DslKitSteps(
          activeIndex: _step,
          steps: const [
            (title: '选择皮肤', desc: '双模色阶'),
            (title: '编排布局', desc: 'DSL 组件'),
            (title: '多端验收', desc: '手机桌面TV'),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => setState(() => _step = (_step + 1) % 3),
            child: const Text('切换下一步'),
          ),
        ),
      ],
    );
  }

  Widget _chipRow(
    DeepUiTokens t,
    String label,
    List<String> items,
    String selected,
    ValueChanged<String> onSelect,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(width: 40, child: Text(label, style: DeepTypography.caption(t))),
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                SharedStatusPill(
                  label: item,
                  filled: item == selected,
                  color: item == selected ? t.accent : t.textSecondary,
                  onTap: () => onSelect(item),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
