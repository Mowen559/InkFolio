import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule.dart';
import 'tv_focusable_card.dart';

/// 海阔视界小程序手风琴折叠分组侧边栏 (HikerAccordionSidebar)
/// 100% 对齐 PC 桌面端 `HikerSidebar`：
/// 1. 顶栏搜索栏（实时模糊检索小程序名称、作者与分组）；
/// 2. 横向分类筛选胶囊（全部 / 影视 / 工具 / 音频 / 未分组）；
/// 3. 手风琴分组折叠（# / 推荐 / 影视 / 音频 / 未分组），支持折叠/展开与组内计数；
/// 4. 单字矢量彩质头像 / 网络图标，高亮选中指示与一键直切执行；
/// 5. 底部快捷功能入口（口令导入、离线缓存、规则管理）。
class HikerAccordionSidebar extends StatefulWidget {
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onRefreshRules;
  final VoidCallback onOpenImport;
  final VoidCallback? onOpenDownloads;

  const HikerAccordionSidebar({
    super.key,
    required this.rules,
    required this.currentRule,
    required this.onSelectRule,
    required this.onRefreshRules,
    required this.onOpenImport,
    this.onOpenDownloads,
  });

  @override
  State<HikerAccordionSidebar> createState() => _HikerAccordionSidebarState();
}

class _HikerAccordionSidebarState extends State<HikerAccordionSidebar> {
  String _searchQuery = '';
  String _selectedCategory = '全部';
  final Set<String> _collapsedGroups = {};
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// 智能解析规则的分组名称
  String _resolveGroupName(HikerRule rule) {
    final raw = (rule.group ?? '').trim();
    if (raw.isEmpty || raw == '默认' || raw == '未分类') {
      return '未分组';
    }
    return raw;
  }

  /// 智能推断规则的大分类（用于顶部胶囊筛选）
  String _resolveCategoryTag(HikerRule rule) {
    final grp = (rule.group ?? '').trim();
    if (grp.isNotEmpty && grp != '默认' && grp != '未分类') {
      if (grp == '影视' || grp == '视频') return '影视';
      if (grp == '音乐') return '音乐';
      if (grp == '小说' || grp == '阅读') return '小说';
      if (grp == '漫画' || grp == '动漫') return '漫画';
      if (grp == '听书' || grp == '音频') return '听书';
      if (grp == '模板') return '模板';
      if (grp == '工具') return '工具';
      return grp;
    }

    final title = rule.title.toLowerCase();
    final type = (rule.type ?? '').toLowerCase();

    if (type.contains('video') || title.contains('影') || title.contains('视') || title.contains('看') || title.contains('剧')) {
      return '影视';
    }
    if (type.contains('music') || title.contains('音乐') || title.contains('歌曲') || title.contains('歌词') || title.contains('fm') || title.contains('酷狗') || title.contains('网易云') || title.contains('酷我') || title.contains('咪咕') || title.contains('qq音乐')) {
      return '音乐';
    }
    if (type.contains('novel') || type.contains('book') || title.contains('小说') || title.contains('读') || title.contains('书')) {
      return '小说';
    }
    if (type.contains('comic') || type.contains('manga') || title.contains('漫')) {
      return '漫画';
    }
    if (type.contains('audio') || title.contains('音') || title.contains('听书') || title.contains('电台')) {
      return '听书';
    }
    if (type.contains('template') || title.contains('模板') || title.contains('template') || title.contains('接口')) {
      return '模板';
    }
    if (type.contains('tool') || title.contains('工具') || title.contains('盒') || title.contains('仓库') || title.contains('盘')) {
      return '工具';
    }
    return '未分组';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // 1. 过滤规则列表
    final query = _searchQuery.trim().toLowerCase();
    final filteredRules = widget.rules.where((r) {
      // 0. 严格排除子接口扩展口令及附属于母体的非主程序（例如 rule_interface）
      if (r.type == 'rule_interface' || r.type == 'sub_rule') return false;
      if (r.findRule == null && r.sourceJson != null && r.sourceJson!.contains('"type":"rule_interface"')) return false;

      if (query.isNotEmpty) {
        final matchTitle = r.title.toLowerCase().contains(query);
        final matchAuthor = r.author.toLowerCase().contains(query);
        final matchGroup = (r.group ?? '').toLowerCase().contains(query);
        if (!matchTitle && !matchAuthor && !matchGroup) return false;
      }

      if (_selectedCategory != '全部') {
        final tag = _resolveCategoryTag(r);
        if (_selectedCategory != tag) return false;
      }

      return true;
    }).toList();

    // 2. 按分组聚合并确保内置分组绝对排在最前边
    final Map<String, List<HikerRule>> rawGrouped = {};
    for (final r in filteredRules) {
      final grp = _resolveGroupName(r);
      rawGrouped.putIfAbsent(grp, () => []).add(r);
    }

    final Map<String, List<HikerRule>> grouped = {};
    for (final std in ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具']) {
      if (rawGrouped.containsKey(std)) {
        grouped[std] = rawGrouped.remove(std)!;
      }
    }
    final remainingGroupKeys = rawGrouped.keys.where((k) => k != '未分组').toList()..sort();
    for (final k in remainingGroupKeys) {
      grouped[k] = rawGrouped.remove(k)!;
    }
    if (rawGrouped.containsKey('未分组')) {
      grouped['未分组'] = rawGrouped.remove('未分组')!;
    }

    // 确保当前选中小程序所在的分组不被自动折叠
    if (widget.currentRule != null) {
      final activeGrp = _resolveGroupName(widget.currentRule!);
      _collapsedGroups.remove(activeGrp);
    }

    // 计算各大分类的规则计数
    final Map<String, int> catCounts = {};
    for (final r in widget.rules) {
      final tag = _resolveCategoryTag(r);
      catCounts[tag] = (catCounts[tag] ?? 0) + 1;
    }

    return Container(
      width: double.infinity,
      color: theme.scaffoldBackgroundColor,
      child: Column(
        children: [
          // A. 顶部搜索栏与刷新
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (!_searchFocusNode.hasFocus) _searchFocusNode.requestFocus();
                      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
                    },
                    child: Container(
                      height: 38,
                      decoration: BoxDecoration(
                        color: isDark ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35) : theme.colorScheme.surfaceContainerHighest.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: 18, color: theme.hintColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _searchController, focusNode: _searchFocusNode, textAlignVertical: TextAlignVertical.center,
                              style: const TextStyle(fontSize: 13),
                              decoration: InputDecoration(
                                hintText: '搜索小程序、作者或分组', hintStyle: TextStyle(fontSize: 12.5, color: theme.hintColor),
                                filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none,
                                isDense: true, contentPadding: const EdgeInsets.symmetric(vertical: 9),
                              ),
                              onChanged: (val) => setState(() => _searchQuery = val),
                            ),
                          ),
                          if (_searchQuery.isNotEmpty)
                            GestureDetector(
                              onTap: () { _searchController.clear(); setState(() => _searchQuery = ''); },
                              child: Icon(Icons.close_rounded, size: 16, color: theme.hintColor),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  tooltip: '重新读取规则',
                  onPressed: widget.onRefreshRules,
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.tune_rounded, size: 20),
                  tooltip: '小程序管理',
                  onPressed: widget.onOpenImport,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),

          // B. 类别横向筛选胶囊栏 (支持标准硬性分组与自定义分组，内置分组绝对排在最前边)
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                _buildCategoryPill('全部', widget.rules.length),
                for (final std in ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具'])
                  if ((catCounts[std] ?? 0) > 0)
                    _buildCategoryPill(std, catCounts[std]!),
                for (final entry in catCounts.entries)
                  if (!['影视', '音乐', '小说', '漫画', '听书', '模板', '工具', '未分组'].contains(entry.key) && entry.value > 0)
                    _buildCategoryPill(entry.key, entry.value),
                if ((catCounts['未分组'] ?? 0) > 0)
                  _buildCategoryPill('未分组', catCounts['未分组']!),
              ],
            ),
          ),

          const SizedBox(height: 6),
          Divider(
            height: 1,
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          ),

          // C. 手风琴分组规则主体列表
          Expanded(
            child: grouped.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '未找到符合条件的小程序',
                        style: TextStyle(fontSize: 13, color: theme.hintColor),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: grouped.length,
                    itemBuilder: (ctx, idx) {
                      final groupName = grouped.keys.elementAt(idx);
                      final items = grouped[groupName]!;
                      final isCollapsed = _collapsedGroups.contains(groupName);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. 分组表头 (支持遥控器寻焦与点击折叠/展开)
                          TvFocusable(
                            onTap: () {
                              setState(() {
                                if (isCollapsed) {
                                  _collapsedGroups.remove(groupName);
                                } else {
                                  _collapsedGroups.add(groupName);
                                }
                              });
                            },
                            borderRadius: BorderRadius.circular(10),
                            scaleMultiplier: 1.02,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              child: Row(
                                children: [
                                  Icon(
                                    isCollapsed
                                        ? Icons.keyboard_arrow_right_rounded
                                        : Icons.keyboard_arrow_down_rounded,
                                    size: 18,
                                    color: theme.hintColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    groupName,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${items.length}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: theme.hintColor.withOpacity(0.8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // 2. 分组内小程序条目列表
                          if (!isCollapsed)
                            ...items.map((rule) {
                              final isSelected = rule.id == widget.currentRule?.id;
                              return _buildRuleTile(context, rule, isSelected);
                            }),
                        ],
                      );
                    },
                  ),
          ),

          // D. 底部工具栏
          Divider(
            height: 1,
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '已就绪 ${widget.rules.length} 款小程序',
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
                if (widget.onOpenDownloads != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.download_for_offline_outlined, size: 16),
                    label: const Text('离线缓存', style: TextStyle(fontSize: 12)),
                    onPressed: widget.onOpenDownloads,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 类别胶囊单项
  Widget _buildCategoryPill(String title, int count) {
    final theme = Theme.of(context);
    final isSelected = _selectedCategory == title;
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: () {
        setState(() => _selectedCategory = title);
      },
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.05,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF1E293B))
              : (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.3)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.5)),
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected
                    ? (isDark ? Colors.black87 : Colors.white)
                    : theme.textTheme.bodyMedium?.color?.withOpacity(0.75),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: isSelected
                    ? (isDark ? Colors.black54 : Colors.white70)
                    : theme.hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 规则单项 Tile (包含单字头像/网络图标、规则名、作者、高亮选中态)
  Widget _buildRuleTile(BuildContext context, HikerRule rule, bool isSelected) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // 根据规则名称计算稳定的单字徽标底色
    final initialChar = rule.title.isNotEmpty ? rule.title.characters.first : '视';
    final colors = [
      const Color(0xFF3B82F6), // 蓝
      const Color(0xFF10B981), // 绿
      const Color(0xFF8B5CF6), // 紫
      const Color(0xFFF59E0B), // 琥珀
      const Color(0xFFEC4899), // 粉
      const Color(0xFF06B6D4), // 青
    ];
    final avatarBg = colors[rule.title.hashCode.abs() % colors.length];

    return TvFocusable(
      onTap: () => widget.onSelectRule(rule),
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.4)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.65))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: isSelected
              ? Border.all(
                  color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.08),
                  width: 0.8,
                )
              : null,
        ),
        child: Row(
          children: [
            // 单字彩质头像 / 网络图标
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: avatarBg.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Text(
                initialChar,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: avatarBg,
                ),
              ),
            ),
            const SizedBox(width: 10),

            // 规则名 + 作者
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    rule.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      color: isSelected
                          ? theme.textTheme.titleMedium?.color
                          : theme.textTheme.bodyMedium?.color?.withOpacity(0.9),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rule.author.isNotEmpty ? rule.author : '官方内置',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.hintColor.withOpacity(0.85),
                    ),
                  ),
                ],
              ),
            ),

            // 当前选中的指示小圆点或对勾
            if (isSelected)
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.primary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
