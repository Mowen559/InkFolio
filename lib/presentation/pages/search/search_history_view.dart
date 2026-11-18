import 'package:flutter/material.dart';

/// 搜索历史、热门发现与热搜榜单视图 (SearchHistoryView)
///
/// 专职负责：
/// 1. 最近搜索历史记录标签云、单项删除与一键清空；
/// 2. 热门发现推荐词一键搜索；
/// 3. 全网热搜风向标排行榜（热播影视/高分动漫/神作美剧）与分类切换。
class SearchHistoryView extends StatefulWidget {
  final List<String> historyKeywords;
  final ValueChanged<String> onSelectKeyword;
  final VoidCallback onClearHistory;
  final ValueChanged<String> onDeleteHistoryKeyword;

  const SearchHistoryView({
    super.key,
    required this.historyKeywords,
    required this.onSelectKeyword,
    required this.onClearHistory,
    required this.onDeleteHistoryKeyword,
  });

  @override
  State<SearchHistoryView> createState() => _SearchHistoryViewState();
}

class _SearchHistoryViewState extends State<SearchHistoryView> {
  int _selectedRankCategoryIndex = 0;

  static const List<Map<String, dynamic>> _rankCategories = [
    {
      'title': '热播影视榜',
      'icon': Icons.movie_filter_rounded,
      'color': Colors.redAccent,
      'items': [
        {'title': '流浪地球 2', 'sub': '4K杜比 · 50岁以上出列', 'hot': '985万热度', 'tag': '科幻巨制', 'score': '9.3'},
        {'title': '繁花', 'sub': '王家卫执导 · 黄河路风云', 'hot': '942万热度', 'tag': '年代传奇', 'score': '9.2'},
        {'title': '沙丘 2', 'sub': 'IMAX全景声 · 厄拉科斯救世主', 'hot': '910万热度', 'tag': '史诗科幻', 'score': '9.0'},
        {'title': '奥本海默', 'sub': '诺兰执导 · 盗火者的宿命', 'hot': '886万热度', 'tag': '传记历史', 'score': '9.1'},
        {'title': '庆余年 第二季', 'sub': '范闲京都朝堂绝境破局', 'hot': '865万热度', 'tag': '权谋古装', 'score': '8.8'},
        {'title': '周处除三害', 'sub': '阮经天主演 · 硬核动作', 'hot': '820万热度', 'tag': '犯罪动作', 'score': '8.7'},
      ],
    },
    {
      'title': '高分动漫榜',
      'icon': Icons.animation_rounded,
      'color': Colors.deepOrangeAccent,
      'items': [
        {'title': '咒术回战 第二季', 'sub': '涩谷事变篇 · 巅峰对决', 'hot': '960万热度', 'tag': '热血奇幻', 'score': '9.4'},
        {'title': '葬送的芙莉莲', 'sub': '长寿精灵旅途与记忆诗篇', 'hot': '935万热度', 'tag': '治愈神作', 'score': '9.6'},
        {'title': '进击的巨人 最终季', 'sub': '完结篇后篇 · 自由的代价', 'hot': '918万热度', 'tag': '热血史诗', 'score': '9.8'},
        {'title': '鬼灭之刃 柱训练篇', 'sub': '九柱集结 · 迎战无限城', 'hot': '890万热度', 'tag': '燃爆热血', 'score': '9.2'},
        {'title': '间谍过家家 代号白', 'sub': '阿尼亚全家大冒险', 'hot': '850万热度', 'tag': '日常搞笑', 'score': '8.8'},
        {'title': '铃芽之旅', 'sub': '新海诚灾难与救赎三部曲', 'hot': '830万热度', 'tag': '奇幻冒险', 'score': '9.0'},
      ],
    },
    {
      'title': '神作美剧榜',
      'icon': Icons.tv_rounded,
      'color': Colors.indigoAccent,
      'items': [
        {'title': '绝命毒师', 'sub': '高智商化学老师犯罪神剧', 'hot': '972万热度', 'tag': '高分必看', 'score': '9.6'},
        {'title': '权力的游戏', 'sub': '维斯特洛大陆凛冬将至', 'hot': '940万热度', 'tag': '奇幻史诗', 'score': '9.3'},
        {'title': '漫长的季节', 'sub': '辛爽执导 · 东北往事回响', 'hot': '925万热度', 'tag': '生活悬疑', 'score': '9.4'},
        {'title': '怪奇物语', 'sub': '霍金斯小镇逆世界冒险', 'hot': '895万热度', 'tag': '复古科幻', 'score': '9.2'},
        {'title': '黑镜', 'sub': '科技寓言与人性深度剖析', 'hot': '870万热度', 'tag': '脑洞惊悚', 'score': '9.4'},
        {'title': '三体', 'sub': '不要回答 · 宇宙级文明对决', 'hot': '840万热度', 'tag': '硬核科幻', 'score': '8.9'},
      ],
    },
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final currentRankCategory =
        _rankCategories[_selectedRankCategoryIndex.clamp(0, _rankCategories.length - 1)];
    final List<Map<String, dynamic>> rankItems =
        List<Map<String, dynamic>>.from(currentRankCategory['items'] ?? []);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. 搜索历史
              if (widget.historyKeywords.isNotEmpty) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.history_rounded, size: 18, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        const Text(
                          '搜索历史',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      tooltip: '清空历史',
                      splashRadius: 16,
                      onPressed: widget.onClearHistory,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: widget.historyKeywords.map((kw) {
                    return InputChip(
                      label: Text(kw, style: const TextStyle(fontSize: 12)),
                      backgroundColor: isDark
                          ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.3)
                          : theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      onPressed: () => widget.onSelectKeyword(kw),
                      onDeleted: () => widget.onDeleteHistoryKeyword(kw),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 24),
              ],

              // 2. 热门发现
              const Row(
                children: [
                  Icon(Icons.local_fire_department_rounded, size: 18, color: Colors.deepOrange),
                  SizedBox(width: 6),
                  Text('热门发现', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  '流浪地球 2',
                  '繁花',
                  '咒术回战',
                  '沙丘 2',
                  '奥本海默',
                  '庆余年',
                  '三体',
                  '黑神话悟空',
                  '进击的巨人',
                ].map((tag) {
                  return ActionChip(
                    label: Text(tag, style: const TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    onPressed: () => widget.onSelectKeyword(tag),
                  );
                }).toList(),
              ),
              const SizedBox(height: 28),

              // 3. 全网热度风向标排行榜
              LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 450;
                  final titleWidget = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: (currentRankCategory['color'] as Color? ?? Colors.redAccent)
                              .withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          currentRankCategory['icon'] as IconData? ?? Icons.trending_up_rounded,
                          size: 17,
                          color: currentRankCategory['color'] as Color? ?? Colors.redAccent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '全网热搜风向标',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ],
                  );

                  final chipsWidget = SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(_rankCategories.length, (idx) {
                        final cat = _rankCategories[idx];
                        final isCatSelected = idx == _selectedRankCategoryIndex;
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            label: Text(
                              cat['title'] as String,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: isCatSelected ? FontWeight.bold : FontWeight.normal,
                                color: isCatSelected ? theme.colorScheme.primary : theme.hintColor,
                              ),
                            ),
                            selected: isCatSelected,
                            onSelected: (selected) {
                              if (selected && mounted) {
                                setState(() => _selectedRankCategoryIndex = idx);
                              }
                            },
                          ),
                        );
                      }),
                    ),
                  );

                  if (isNarrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        titleWidget,
                        const SizedBox(height: 8),
                        chipsWidget,
                      ],
                    );
                  }

                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      titleWidget,
                      chipsWidget,
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),

              // 响应式双列或单列排行榜栅格
              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 640;
                  final crossAxisCount = isWide ? 2 : 1;
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: rankItems.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      mainAxisExtent: 64,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 8,
                    ),
                    itemBuilder: (ctx, index) {
                      final item = rankItems[index];
                      final rankNumber = index + 1;
                      Color rankColor;
                      if (rankNumber == 1) {
                        rankColor = const Color(0xFFFF4D4F); // 冠军红
                      } else if (rankNumber == 2) {
                        rankColor = const Color(0xFFFF7A45); // 亚军橙
                      } else if (rankNumber == 3) {
                        rankColor = const Color(0xFFFAAD14); // 季军金
                      } else {
                        rankColor = theme.hintColor.withOpacity(0.5);
                      }

                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => widget.onSelectKeyword(item['title'] as String),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: isDark
                                ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.2)
                                : theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withOpacity(0.04)
                                  : Colors.black.withOpacity(0.04),
                            ),
                          ),
                          child: Row(
                            children: [
                              // 排名序号
                              SizedBox(
                                width: 24,
                                child: Text(
                                  '$rankNumber',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                    color: rankColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // 标题与副标题
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            item['title'] as String,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (item['tag'] != null) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme.primary.withOpacity(0.1),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              item['tag'] as String,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: theme.colorScheme.primary,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item['sub'] as String,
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
                              const SizedBox(width: 8),
                              // 评分/热度
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.star_rounded, size: 13, color: Colors.amber),
                                      const SizedBox(width: 2),
                                      Text(
                                        item['score'] as String,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.amber,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item['hot'] as String,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: theme.hintColor.withOpacity(0.7),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
