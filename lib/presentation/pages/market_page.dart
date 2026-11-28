import 'package:flutter/material.dart';
import '../../core/market/market_service.dart';
import '../../domain/models/rule.dart';
import '../components/tv_focusable_card.dart';
import 'rules/rule_import_group_selector.dart';
import 'rules/rule_import_post_prompt.dart';
import 'sync/rule_sources_subpage.dart';

/// 规则仓库与生态市场中心 (MarketPage)
class MarketPage extends StatefulWidget {
  const MarketPage({super.key});

  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage> {
  String _selectedCategory = '全部';
  String _searchKeyword = '';

  List<MarketRuleItem> _allMarketRules = [];
  Map<String, HikerRule> _installedMap = {};
  bool _hasConfiguredSource = false;
  bool _isLoading = true;
  String? _installingId;

  /// 从远程市场返回的数据动态聚合分类，绝对不硬编码静态分类
  List<String> get _categories {
    final set = <String>{'全部'};
    for (final r in _allMarketRules) {
      if (r.category.trim().isNotEmpty) {
        set.add(r.category.trim());
      }
    }
    return set.toList();
  }

  @override
  void initState() {
    super.initState();
    _loadMarketData();
  }

  Future<void> _loadMarketData({bool forceRefresh = false}) async {
    setState(() => _isLoading = true);
    final activeUrl = await MarketService.instance.getSubscriptionUrl();
    final hasSource = activeUrl != null && activeUrl.trim().isNotEmpty;
    final rules = hasSource
        ? await MarketService.instance.fetchMarketRules(
            subscriptionUrl: activeUrl,
            forceRefresh: forceRefresh,
          )
        : const <MarketRuleItem>[];
    final installed = await MarketService.instance.getInstalledRuleMap();

    if (mounted) {
      setState(() {
        _hasConfiguredSource = hasSource;
        _allMarketRules = rules;
        _installedMap = installed;
        _isLoading = false;
        if (!_categories.contains(_selectedCategory)) {
          _selectedCategory = '全部';
        }
      });
    }
  }

  List<MarketRuleItem> get _filteredRules {
    return _allMarketRules.where((r) {
      final matchCategory =
          _selectedCategory == '全部' || r.category == _selectedCategory;
      final matchKeyword = _searchKeyword.isEmpty ||
          r.title.toLowerCase().contains(_searchKeyword.toLowerCase()) ||
          r.author.toLowerCase().contains(_searchKeyword.toLowerCase()) ||
          r.description.toLowerCase().contains(_searchKeyword.toLowerCase());
      return matchCategory && matchKeyword;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('规则仓库'),
        actions: [
          IconButton(
            icon: const Icon(Icons.source_outlined),
            tooltip: '管理规则仓库源',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const RuleSourcesSubpage()),
              ).then((_) => _loadMarketData(forceRefresh: true));
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '强制同步最新规则索引',
            onPressed: () => _loadMarketData(forceRefresh: true),
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. 顶部搜索栏
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                hintText: '搜索精选小程序、规则作者或关键词...',
                prefixIcon: const Icon(Icons.search),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: theme.dividerColor),
                ),
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
              ),
              onChanged: (val) {
                setState(() => _searchKeyword = val.trim());
              },
            ),
          ),

          // 2. 分类筛选胶囊栏
          SizedBox(
            height: 48,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) {
                final cat = _categories[idx];
                final isSelected = cat == _selectedCategory;
                return ChoiceChip(
                  label: Text(cat),
                  selected: isSelected,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() => _selectedCategory = cat);
                    }
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          // 3. 市场规则卡片列表
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredRules.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                !_hasConfiguredSource
                                    ? Icons.source_outlined
                                    : (_allMarketRules.isEmpty ? Icons.cloud_off_rounded : Icons.storefront_outlined),
                                size: 56,
                                color: Colors.grey.withOpacity(0.4),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                !_hasConfiguredSource
                                    ? '未配置规则仓库'
                                    : (_allMarketRules.isEmpty ? '未拉取到规则列表' : '未找到匹配的小程序规则'),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                !_hasConfiguredSource
                                    ? '请先在「规则仓库」中填写并启用您的订阅地址，市场列表将仅从已配置仓库拉取。'
                                    : (_allMarketRules.isEmpty
                                        ? '当前激活的规则仓库未返回有效数据或连接超时，请检查仓库地址后重试。'
                                        : '未找到符合当前搜索或筛选条件的小程序规则，请尝试切换分类或更换搜索关键词。'),
                                style: const TextStyle(color: Colors.grey, fontSize: 13, height: 1.5),
                                textAlign: TextAlign.center,
                              ),
                              if (_allMarketRules.isEmpty) ...[
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  icon: const Icon(Icons.source_outlined, size: 18),
                                  label: Text(!_hasConfiguredSource ? '前往添加规则仓库' : '管理规则仓库'),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => const RuleSourcesSubpage()),
                                    ).then((_) => _loadMarketData(forceRefresh: true));
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        itemCount: _filteredRules.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (ctx, idx) {
                          final item = _filteredRules[idx];
                          return _buildMarketCard(item);
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildMarketCard(MarketRuleItem item) {
    final installedRule = _installedMap[item.title];
    final isInstalled = installedRule != null;
    final hasUpdate = isInstalled &&
        MarketService.compareVersions(item.version, installedRule.version) > 0;

    return TvFocusableCard(
      onTap: () => _handleInstall(item),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Theme.of(context).dividerColor.withOpacity(0.12),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // 规则图标/分类徽标
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(
                      item.category.trim().isNotEmpty
                          ? item.category.trim().characters.first
                          : '规',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item.title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'v${item.version}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '作者: ${item.author} · 分类: ${item.category}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.color
                              ?.withOpacity(0.7),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildActionButton(
                  item: item,
                  isInstalled: isInstalled,
                  hasUpdate: hasUpdate,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.description,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.color
                    ?.withOpacity(0.85),
                height: 1.35,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required MarketRuleItem item,
    required bool isInstalled,
    required bool hasUpdate,
  }) {
    final isOperating = _installingId == item.id;
    if (isOperating) {
      return const SizedBox(
        width: 84,
        height: 34,
        child: Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }

    if (hasUpdate) {
      return FilledButton.tonal(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        ),
        onPressed: _installingId != null ? null : () => _handleInstall(item),
        child: const Text('更新升级'),
      );
    }

    if (isInstalled) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        icon: const Icon(Icons.check_circle_outline, size: 16, color: Colors.green),
        label: const Text('已导入', style: TextStyle(color: Colors.green)),
        onPressed: _installingId != null ? null : () => _handleInstall(item),
      );
    }

    return FilledButton.icon(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      icon: const Icon(Icons.download_rounded, size: 16),
      onPressed: _installingId != null ? null : () => _handleInstall(item),
      label: const Text('一键导入'),
    );
  }

  Future<void> _handleInstall(MarketRuleItem item) async {
    final alreadyInstalled = _installedMap.containsKey(item.title);
    PreImportGroupChoice? groupChoice;
    if (!alreadyInstalled) {
      final previewRule = item.toHikerRule();
      groupChoice = await RuleImportGroupSelector.showPreImportGroupDialog(
        context: context,
        title: item.title,
        previewRules: [previewRule],
        badgeLabel: item.category,
      );
      if (groupChoice == null || !mounted) return;
    }

    setState(() => _installingId = item.id);
    try {
      final importedRule = await MarketService.instance.installOrUpdateRule(
        item,
        setActive: false,
        targetGroup: groupChoice?.targetGroup,
        useAutoGroupRecommendation: groupChoice?.useAutoRecommendation ?? false,
      );
      final installed = await MarketService.instance.getInstalledRuleMap();
      if (mounted) {
        setState(() {
          _installedMap = installed;
          _installingId = null;
        });
        await RuleImportPostPrompt.showAndMaybeOpen(
          context: context,
          importedRules: [importedRule],
          message: '成功导入小程序: ${importedRule.title}',
          onOpenRule: (rule) {
            if (mounted) Navigator.of(context).pop(rule);
          },
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _installingId = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('⚠️ 导入失败: $e')),
        );
      }
    }
  }
}
