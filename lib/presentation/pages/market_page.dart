import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/market/market_service.dart';
import '../../core/market/rule_import_service.dart';
import '../../domain/models/rule.dart';
import '../components/tv_focusable_card.dart';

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
  bool _isLoading = true;
  String? _installingId;
  String? _activeSubscriptionUrl;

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
    final rules = await MarketService.instance.fetchMarketRules(forceRefresh: forceRefresh);
    final installed = await MarketService.instance.getInstalledRuleMap();

    if (mounted) {
      setState(() {
        _activeSubscriptionUrl = activeUrl;
        _allMarketRules = rules;
        _installedMap = installed;
        _isLoading = false;
        if (!_categories.contains(_selectedCategory)) {
          _selectedCategory = '全部';
        }
      });
    }
  }

  Future<void> _showSubscriptionSourceDialog() async {
    final currentUrl = await MarketService.instance.getSubscriptionUrl() ?? '';
    final controller = TextEditingController(text: currentUrl);

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.rss_feed, size: 20),
            SizedBox(width: 8),
            Text('规则订阅源设置', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '输入任意兼容 rules-index.json 的网络订阅源地址。DeepCloud 遵循纯净沙箱原则，未配置订阅源时不产生任何网络流量。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                hintText: 'https://.../rules-index.json',
                labelText: '订阅源 URL',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          if (currentUrl.isNotEmpty)
            TextButton(
              onPressed: () async {
                await MarketService.instance.setSubscriptionUrl(null);
                if (ctx.mounted) Navigator.pop(ctx);
                _loadMarketData(forceRefresh: true);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已清空订阅源，已切换为空白中立状态')),
                  );
                }
              },
              child: const Text('清空', style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final newUrl = controller.text.trim();
              await MarketService.instance.setSubscriptionUrl(newUrl.isNotEmpty ? newUrl : null);
              if (ctx.mounted) Navigator.pop(ctx);
              _loadMarketData(forceRefresh: true);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(newUrl.isNotEmpty ? '订阅源已更新并重新加载' : '已清空订阅源')),
                );
              }
            },
            child: const Text('保存并同步'),
          ),
        ],
      ),
    );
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
            icon: const Icon(Icons.tune),
            tooltip: '规则订阅源设置',
            onPressed: _showSubscriptionSourceDialog,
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
                fillColor: theme.colorScheme.surfaceVariant.withOpacity(0.35),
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
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _activeSubscriptionUrl == null || _activeSubscriptionUrl!.isEmpty
                                  ? Icons.rss_feed
                                  : Icons.storefront_outlined,
                              size: 56,
                              color: Colors.grey.withOpacity(0.4),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              _activeSubscriptionUrl == null || _activeSubscriptionUrl!.isEmpty
                                  ? '未配置规则订阅源'
                                  : '当前订阅源暂无匹配规则',
                              style: const TextStyle(color: Colors.grey, fontSize: 15, fontWeight: FontWeight.w500),
                            ),
                            const SizedBox(height: 8),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 32),
                              child: Text(
                                _activeSubscriptionUrl == null || _activeSubscriptionUrl!.isEmpty
                                    ? 'DeepCloud 是中立通用的规则运行沙箱，不预置任何内容。\n请点击下方按钮配置自定义网络订阅源。'
                                    : '当前订阅源未返回规则条目，您可以检查地址或重新配置。',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.grey, fontSize: 12),
                              ),
                            ),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              onPressed: _showSubscriptionSourceDialog,
                              icon: const Icon(Icons.add_link, size: 18),
                              label: Text(_activeSubscriptionUrl == null || _activeSubscriptionUrl!.isEmpty ? '配置规则订阅源' : '修改订阅源'),
                            ),
                          ],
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
          color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.35),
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
    setState(() => _installingId = item.id);
    try {
      final importedRule = await MarketService.instance.installOrUpdateRule(item);
      final installed = await MarketService.instance.getInstalledRuleMap();
      if (mounted) {
        setState(() {
          _installedMap = installed;
          _installingId = null;
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ 已一键导入「${importedRule.title}」v${importedRule.version}'),
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: '立即使用',
              onPressed: () async {
                await AppDatabase.instance.setActiveRuleId(importedRule.id);
                RuleImportService.changeNotifier.notifyRuleChanged();
                if (mounted) Navigator.of(context).pop(importedRule);
              },
            ),
          ),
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
