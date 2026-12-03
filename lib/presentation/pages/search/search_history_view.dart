import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import 'search_discovery_loader.dart';

/// 搜索历史与插件供词榜单视图（纯白盒架构：客户端零内置剧名，所有热榜/推荐词均由用户导入的发现组件动态供给）
class SearchHistoryView extends StatefulWidget {
  final List<String> historyKeywords;
  final SearchDiscoveryBundle discovery;
  final bool isLoadingDiscovery;
  final ValueChanged<String> onSelectKeyword;
  final VoidCallback onClearHistory;
  final ValueChanged<String> onDeleteHistoryKeyword;

  const SearchHistoryView({
    super.key,
    required this.historyKeywords,
    this.discovery = SearchDiscoveryBundle.empty,
    this.isLoadingDiscovery = false,
    required this.onSelectKeyword,
    required this.onClearHistory,
    required this.onDeleteHistoryKeyword,
  });

  @override
  State<SearchHistoryView> createState() => _SearchHistoryViewState();
}

class _SearchHistoryViewState extends State<SearchHistoryView> {
  int _selectedRankCategoryIndex = 0;

  static Color _parseColor(String hex, Color fallback) {
    final cleaned = hex.replaceFirst('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      if (val != null) return Color(val);
    }
    return fallback;
  }

  static IconData _resolveIcon(String name) {
    switch (name) {
      case 'animation':
        return Icons.animation_rounded;
      case 'tv':
        return Icons.tv_rounded;
      case 'movie':
        return Icons.movie_filter_rounded;
      default:
        return Icons.trending_up_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final cats = widget.discovery.categories;
    final hasRanks = cats.isNotEmpty;
    final currentCat = hasRanks ? cats[_selectedRankCategoryIndex.clamp(0, cats.length - 1)] : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.historyKeywords.isNotEmpty) ...[
                _buildHistorySection(theme, isDark, isTv),
                const SizedBox(height: 24),
              ],
              if (widget.discovery.hotTags.isNotEmpty) ...[
                _buildHotTagsSection(theme, isDark, isTv),
                const SizedBox(height: 26),
              ],
              if (currentCat != null)
                _buildPluginRankSection(theme, isDark, isTv, cats, currentCat)
              else if (widget.isLoadingDiscovery)
                _buildDiscoveryLoadingState(theme, isDark)
              else if (widget.discovery.hotTags.isEmpty)
                _buildNeutralDiscoveryGuide(theme, isDark),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHistorySection(ThemeData theme, bool isDark, bool isTv) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.history_rounded, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                const Text('搜索历史', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
              ],
            ),
            TvFocusable(
              borderRadius: BorderRadius.circular(14),
              scaleMultiplier: 1.05,
              onTap: widget.onClearHistory,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline_rounded, size: 16),
                    SizedBox(width: 3),
                    Text('清空', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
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
      ],
    );
  }

  Widget _buildHotTagsSection(ThemeData theme, bool isDark, bool isTv) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.local_fire_department_rounded, size: 18, color: Colors.deepOrange),
            const SizedBox(width: 6),
            const Text('热门发现', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
            if (widget.discovery.providerTitle.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                '由「${widget.discovery.providerTitle}」提供',
                style: TextStyle(fontSize: 11.5, color: theme.hintColor),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in widget.discovery.hotTags)
              TvFocusable(
                scaleMultiplier: isTv ? 1.06 : 1.03,
                borderRadius: BorderRadius.circular(16),
                showFocusBorder: false,
                onTap: () => widget.onSelectKeyword(tag),
                builder: (_, isFocused) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                  decoration: BoxDecoration(
                    color: isFocused
                        ? theme.colorScheme.primary
                        : (isDark
                            ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.32)
                            : theme.colorScheme.surfaceContainerHighest.withOpacity(0.55)),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isFocused
                          ? Colors.white
                          : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                      width: isFocused ? 1.6 : 0.8,
                    ),
                  ),
                  child: Text(
                    tag,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isFocused ? FontWeight.w700 : FontWeight.w500,
                      color: isFocused ? Colors.white : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPluginRankSection(
    ThemeData theme,
    bool isDark,
    bool isTv,
    List<SearchDiscoveryCategory> cats,
    SearchDiscoveryCategory currentCat,
  ) {
    final accent = _parseColor(currentCat.colorHex, Colors.redAccent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 450;
            final titleWidget = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: accent.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                  child: Icon(_resolveIcon(currentCat.iconName), size: 17, color: accent),
                ),
                const SizedBox(width: 8),
                const Text('全网热搜风向标', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              ],
            );
            final chipsWidget = SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(cats.length, (idx) {
                  final selected = idx == _selectedRankCategoryIndex;
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: TvFocusable(
                      scaleMultiplier: 1.04,
                      borderRadius: BorderRadius.circular(16),
                      showFocusBorder: false,
                      onTap: () => setState(() => _selectedRankCategoryIndex = idx),
                      builder: (_, isFocused) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                        decoration: BoxDecoration(
                          color: selected
                              ? theme.colorScheme.primary
                              : (isFocused
                                  ? theme.colorScheme.primary.withOpacity(0.16)
                                  : (isDark
                                      ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.28)
                                      : theme.colorScheme.surfaceContainerHighest.withOpacity(0.5))),
                          borderRadius: BorderRadius.circular(16),
                          border: isFocused ? Border.all(color: Colors.white, width: 1.4) : null,
                        ),
                        child: Text(
                          cats[idx].title,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                            color: selected ? theme.colorScheme.onPrimary : theme.hintColor,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            );
            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [titleWidget, const SizedBox(height: 8), chipsWidget],
              );
            }
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [titleWidget, chipsWidget],
            );
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = constraints.maxWidth >= 640 ? 2 : 1;
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: currentCat.items.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: 64,
                crossAxisSpacing: 12,
                mainAxisSpacing: 8,
              ),
              itemBuilder: (ctx, index) => _buildRankTile(theme, isDark, isTv, index, currentCat.items[index]),
            );
          },
        ),
      ],
    );
  }

  Widget _buildRankTile(
    ThemeData theme,
    bool isDark,
    bool isTv,
    int index,
    SearchDiscoveryRankItem item,
  ) {
    final rankNumber = index + 1;
    final rankColor = rankNumber == 1
        ? const Color(0xFFFF4D4F)
        : (rankNumber == 2
            ? const Color(0xFFFF7A45)
            : (rankNumber == 3 ? const Color(0xFFFAAD14) : theme.hintColor.withOpacity(0.55)));
    return TvFocusable(
      scaleMultiplier: isTv ? 1.03 : 1.01,
      borderRadius: BorderRadius.circular(10),
      showFocusBorder: false,
      onTap: () => widget.onSelectKeyword(item.title),
      builder: (_, isFocused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isFocused
              ? theme.colorScheme.primary.withOpacity(isDark ? 0.22 : 0.12)
              : (isDark
                  ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.2)
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.4)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isFocused
                ? theme.colorScheme.primary
                : (isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.04)),
            width: isFocused ? 1.5 : 0.8,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                '$rankNumber',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: rankColor),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (item.tag.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            item.tag,
                            style: TextStyle(fontSize: 10, color: theme.colorScheme.primary, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (item.sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: theme.hintColor.withOpacity(0.85)),
                    ),
                  ],
                ],
              ),
            ),
            if (item.score.isNotEmpty || item.hot.isNotEmpty) ...[
              const SizedBox(width: 8),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (item.score.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded, size: 13, color: Colors.amber),
                        const SizedBox(width: 2),
                        Text(
                          item.score,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.amber),
                        ),
                      ],
                    ),
                  if (item.hot.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(item.hot, style: TextStyle(fontSize: 10, color: theme.hintColor.withOpacity(0.7))),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDiscoveryLoadingState(ThemeData theme, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.22) : theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Text('正在加载发现榜单与热词...', style: TextStyle(fontSize: 13, color: theme.hintColor)),
        ],
      ),
    );
  }

  Widget _buildNeutralDiscoveryGuide(ThemeData theme, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.22) : theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.extension_outlined, size: 22, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '搜索与发现处于纯白盒模式',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
                ),
                const SizedBox(height: 5),
                Text(
                  '客户端不内置任何具体内容标题或推荐榜单，当前仅记录您的本地搜索历史。您可以在规则仓库或插件中心导入声明了发现能力的扩展组件（如「全网热搜风向标」），动态加载外部实时榜单。',
                  style: TextStyle(fontSize: 12.5, height: 1.5, color: theme.hintColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
