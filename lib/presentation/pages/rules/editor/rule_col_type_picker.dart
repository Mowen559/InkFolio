import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';

/// 仿海阔视界展示类型 (col_type) 分组可视化选取弹窗
class RuleColTypePicker {
  RuleColTypePicker._();

  static Future<String?> show(
    BuildContext context, {
    required String currentColType,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => _ColTypePickerSheet(currentColType: currentColType),
    );
  }
}

class _ColTypePickerSheet extends StatefulWidget {
  final String currentColType;

  const _ColTypePickerSheet({required this.currentColType});

  @override
  State<_ColTypePickerSheet> createState() => _ColTypePickerSheetState();
}

class _ColTypePickerSheetState extends State<_ColTypePickerSheet> {
  String _search = '';
  String _category = '全部';

  static const List<String> _categories = [
    '全部',
    '影视海报卡片',
    '文本列表',
    '图片展示',
    '图文封面卡片',
    '图标入口',
    '交互与容器',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _search.trim().toLowerCase();
    final items = HikerRuleDevGuide.colTypeCatalog.where((info) {
      if (_category != '全部' && info.category != _category) return false;
      if (q.isEmpty) return true;
      return info.code.toLowerCase().contains(q) || info.description.toLowerCase().contains(q);
    }).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      maxChildSize: 0.92,
      minChildSize: 0.45,
      expand: false,
      builder: (ctx, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
            child: Row(
              children: [
                const Text(
                  '选择显示样式 (col_type)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: '筛选 col_type（如 movie_3、icon_4、flex_button）',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onChanged: (v) => setState(() => _search = v),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final cat = _categories[idx];
                return ChoiceChip(
                  label: Text(cat),
                  selected: _category == cat,
                  onSelected: (_) => setState(() => _category = cat),
                );
              },
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: ListView.builder(
              controller: scrollCtrl,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              itemCount: items.length,
              itemBuilder: (_, idx) {
                final item = items[idx];
                final selected = item.code == widget.currentColType;
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  selected: selected,
                  selectedTileColor: theme.colorScheme.primary.withAlpha(24),
                  leading: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.category,
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  title: Text(
                    item.code,
                    style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(item.description, style: const TextStyle(fontSize: 12)),
                  trailing: selected ? Icon(Icons.check_circle, color: theme.colorScheme.primary) : null,
                  onTap: () => Navigator.of(context).pop(item.code),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
