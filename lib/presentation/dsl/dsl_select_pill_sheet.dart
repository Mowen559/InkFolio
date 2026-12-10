import 'package:flutter/material.dart';
import 'dsl_editorial_theme_scope.dart';

/// 现代感「切换平台 / 源选择器」底部磨砂抽屉（支持分组胶囊快筛、关键词检索与单选对勾高亮）
class DslSelectPillSheet extends StatefulWidget {
  final String title;
  final List<Map> options;
  final String currentValue;

  const DslSelectPillSheet({
    super.key,
    required this.title,
    required this.options,
    required this.currentValue,
  });

  static Future<Map?> show(
    BuildContext context, {
    required String title,
    required List<Map> options,
    required String currentValue,
  }) {
    return showModalBottomSheet<Map>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DslSelectPillSheet(
        title: title,
        options: options,
        currentValue: currentValue,
      ),
    );
  }

  @override
  State<DslSelectPillSheet> createState() => _DslSelectPillSheetState();
}

class _DslSelectPillSheetState extends State<DslSelectPillSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late bool _showSearch;
  String _query = '';
  String _selectedGroup = '全部';

  List<String> get _groups {
    final seen = <String>{};
    final out = <String>[];
    for (final o in widget.options) {
      final g = _resolveGroup(o);
      if (g.isNotEmpty && seen.add(g)) out.add(g);
    }
    return out;
  }

  static String _resolveGroup(Map o) {
    final sub = '${o['subGroup'] ?? ''}'.trim();
    if (sub.isNotEmpty && sub != 'TVBox / 爬虫') return sub;
    return '${o['group'] ?? ''}'.trim();
  }

  @override
  void initState() {
    super.initState();
    _showSearch = widget.options.length > 10;
    for (final o in widget.options) {
      if ('${o['value'] ?? o['id'] ?? ''}' == widget.currentValue) {
        final g = _resolveGroup(o);
        if (g.isNotEmpty && _groups.length > 1) _selectedGroup = g;
        break;
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final groups = _groups;
    final sheetBg = isDark ? const Color(0xFF151C2C) : const Color(0xFFF6F7FB);

    final filtered = widget.options.where((o) {
      final g = _resolveGroup(o);
      if (_selectedGroup != '全部' && g != _selectedGroup) return false;
      if (_query.isEmpty) return true;
      final label = '${o['label'] ?? o['title'] ?? o['value'] ?? ''}'.toLowerCase();
      return label.contains(_query) || g.toLowerCase().contains(_query);
    }).toList();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.78),
        child: Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.hintColor.withOpacity(0.28),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface),
                      ),
                    ),
                    _CircleIconBtn(
                      icon: _showSearch ? Icons.search_off_rounded : Icons.search_rounded,
                      color: accent,
                      bg: accent.withOpacity(isDark ? 0.16 : 0.10),
                      onTap: () => setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) {
                          _searchCtrl.clear();
                          _query = '';
                        }
                      }),
                    ),
                    const SizedBox(width: 8),
                    _CircleIconBtn(
                      icon: Icons.close_rounded,
                      color: theme.colorScheme.onSurface.withOpacity(0.7),
                      bg: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              if (_showSearch)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: '搜索站点或频道名称...',
                      prefixIcon: Icon(Icons.search_rounded, size: 18, color: theme.hintColor),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: isDark ? Colors.white.withOpacity(0.06) : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              if (groups.length > 1)
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: groups.length + 1,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final label = idx == 0 ? '全部' : groups[idx - 1];
                      final active = label == _selectedGroup;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedGroup = label),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: active
                                ? accent
                                : (isDark ? Colors.white.withOpacity(0.07) : Colors.white),
                            borderRadius: BorderRadius.circular(999),
                            border: active ? null : Border.all(color: theme.dividerColor, width: 0.7),
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : theme.colorScheme.onSurface.withOpacity(0.82),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 10),
              Flexible(
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text('未找到匹配项', style: TextStyle(color: theme.hintColor)),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                        shrinkWrap: true,
                        children: [
                          DslGlassSurface(
                            borderRadius: BorderRadius.circular(20),
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              children: [
                                for (var i = 0; i < filtered.length; i++) ...[
                                  if (i > 0)
                                    Divider(height: 1, indent: 18, endIndent: 18, color: theme.dividerColor),
                                  _OptionTile(
                                    option: filtered[i],
                                    selected: '${filtered[i]['value'] ?? filtered[i]['id'] ?? ''}' == widget.currentValue,
                                    accent: accent,
                                    groupHint: _selectedGroup == '全部' ? _resolveGroup(filtered[i]) : '',
                                    onTap: () => Navigator.of(context).pop(filtered[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleIconBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color bg;
  final VoidCallback onTap;

  const _CircleIconBtn({required this.icon, required this.color, required this.bg, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 34, height: 34, child: Icon(icon, size: 18, color: color)),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  final Map option;
  final bool selected;
  final Color accent;
  final String groupHint;
  final VoidCallback onTap;

  const _OptionTile({
    required this.option,
    required this.selected,
    required this.accent,
    required this.groupHint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = '${option['label'] ?? option['title'] ?? option['value'] ?? ''}';
    final badge = '${option['badge'] ?? ''}'.trim();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? accent : theme.colorScheme.onSurface,
                    ),
                  ),
                  if (groupHint.isNotEmpty || badge.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      [if (groupHint.isNotEmpty) groupHint, if (badge.isNotEmpty) badge].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 20, color: accent)
            else if (badge.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.dividerColor.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(badge, style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
              ),
          ],
        ),
      ),
    );
  }
}
