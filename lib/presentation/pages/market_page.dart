import 'package:flutter/material.dart';
import '../../core/market/market_service.dart';
import '../../domain/models/rule.dart';
import '../components/tv_focusable_card.dart';
import 'market_top_filter_bar.dart';
import 'market/market_capability_tags.dart';
import 'market/market_plaza_tab_view.dart';
import 'market_update_banner.dart';
import 'market_version_history_sheet.dart';
import 'rules/rule_import_group_selector.dart';
import 'rules/rule_import_post_prompt.dart';
import 'sync/rule_sources_subpage.dart';

/// 规则仓库与生态市场中心 (MarketPage)
class MarketPage extends StatefulWidget {
  final String? initialCategory;
  final bool embedded;
  final ValueChanged<HikerRule>? onOpenRule;

  const MarketPage({
    super.key,
    this.initialCategory,
    this.embedded = false,
    this.onOpenRule,
  });

  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage> {
  String _selectedCategory = '全部';
  String _searchKeyword = '';

  List<MarketRuleItem> _allMarketRules = [];
  Map<String, HikerRule> _installedMap = {};
  Map<String, String> _installedInterfaces = {};
  Map<String, String> _installedHashes = {};
  bool _hasConfiguredSource = false;
  bool _isLoading = true;
  bool _isBatchUpdating = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String? _installingId;
  int _marketTab = 0;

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

  bool _appliedInitialCategory = false;

  @override
  void initState() {
    super.initState();
    _loadMarketData();
  }

  static String _resolveCategory(List<String> cats, String? preferred) {
    final p = preferred?.trim() ?? '';
    if (p.isEmpty) return '全部';
    if (cats.contains(p)) return p;
    if (p == 'tool' && cats.contains('工具')) return '工具';
    if (p == 'capability' && cats.contains('能力底座')) return '能力底座';
    if (p == '能力底座' && cats.contains('capability')) return 'capability';
    return (p == '工具' && cats.contains('tool')) ? 'tool' : '全部';
  }

  Future<void> _loadMarketData({bool forceRefresh = false}) async {
    setState(() => _isLoading = true);
    try {
      final activeUrl = await MarketService.instance.getSubscriptionUrl();
      final hasSource = activeUrl != null && activeUrl.trim().isNotEmpty;
      final rules = hasSource
          ? await MarketService.instance.fetchMarketRules(subscriptionUrl: activeUrl, forceRefresh: forceRefresh)
          : const <MarketRuleItem>[];
      final installed = await MarketService.instance.getInstalledRuleMap();
      final installedInterfaces = await MarketService.instance.getInstalledInterfaceVersions();
      final installedHashes = await MarketService.instance.getInstalledHashes();
      if (!mounted) return;
      setState(() {
        _hasConfiguredSource = hasSource;
        _allMarketRules = rules;
        _installedMap = installed;
        _installedInterfaces = installedInterfaces;
        _installedHashes = installedHashes;
        _isLoading = false;
        if (!_appliedInitialCategory && widget.initialCategory != null) {
          _selectedCategory = _resolveCategory(_categories, widget.initialCategory);
          _appliedInitialCategory = true;
        } else if (!_categories.contains(_selectedCategory)) {
          _selectedCategory = '全部';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _hasItemUpdate(MarketRuleItem item) => MarketService.isRuleUpdateAvailable(
        item,
        installedMap: _installedMap,
        installedInterfaces: _installedInterfaces,
        installedHashes: _installedHashes,
      );

  bool _isItemInstalled(MarketRuleItem item) =>
      MarketService.findInstalledRule(item, _installedMap) != null ||
      _installedInterfaces.containsKey(item.id);

  List<MarketRuleItem> get _updatableRules =>
      _allMarketRules.where(_hasItemUpdate).toList();

  Future<void> _handleBatchUpdate(List<MarketRuleItem> items) async {
    if (items.isEmpty || _isBatchUpdating) return;
    setState(() {
      _isBatchUpdating = true;
      _batchDone = 0;
      _batchTotal = items.length;
    });
    await MarketUpdateBanner.runBatchUpdate(
      context,
      items,
      onProgress: (done, total) {
        if (mounted) setState(() => _batchDone = done);
      },
      onComplete: () async {
        final installed = await MarketService.instance.getInstalledRuleMap();
        final installedInterfaces = await MarketService.instance.getInstalledInterfaceVersions();
        final installedHashes = await MarketService.instance.getInstalledHashes();
        if (mounted) {
          setState(() {
            _installedMap = installed;
            _installedInterfaces = installedInterfaces;
            _installedHashes = installedHashes;
            _isBatchUpdating = false;
          });
        }
      },
    );
  }

  List<MarketRuleItem> get _filteredRules {
    final filtered = _allMarketRules.where((r) {
      final matchCategory =
          _selectedCategory == '全部' || r.category == _selectedCategory;
      final matchKeyword = _searchKeyword.isEmpty ||
          r.title.toLowerCase().contains(_searchKeyword.toLowerCase()) ||
          r.author.toLowerCase().contains(_searchKeyword.toLowerCase()) ||
          r.description.toLowerCase().contains(_searchKeyword.toLowerCase());
      return matchCategory && matchKeyword;
    }).toList();
    // 有可用更新的小程序置顶展示，方便用户直接定位并点击更新
    final updatable = <MarketRuleItem>[];
    final others = <MarketRuleItem>[];
    for (final item in filtered) {
      if (_hasItemUpdate(item)) {
        updatable.add(item);
      } else {
        others.add(item);
      }
    }
    return [...updatable, ...others];
  }

  List<Widget> _marketActions(BuildContext context) => [
        IconButton(
          icon: const Icon(Icons.source_outlined),
          tooltip: '管理规则仓库源',
          onPressed: () {
            Navigator.push(context, MaterialPageRoute(builder: (_) => const RuleSourcesSubpage()))
                .then((_) => _loadMarketData(forceRefresh: true));
          },
        ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: '强制同步最新规则索引',
          onPressed: () => _loadMarketData(forceRefresh: true),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = Column(
      children: [
        if (!widget.embedded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('官方仓库'), icon: Icon(Icons.inventory_2_outlined, size: 15)),
                  ButtonSegment(value: 1, label: Text('社区广场'), icon: Icon(Icons.forum_outlined, size: 15)),
                ],
                selected: {_marketTab},
                onSelectionChanged: (v) => setState(() => _marketTab = v.first),
              ),
            ),
          ),
        if (!widget.embedded && _marketTab == 1)
          Expanded(child: MarketPlazaTabView(embedded: widget.embedded, onOpenRule: widget.onOpenRule))
        else ...[
          MarketTopFilterBar(
            embedded: widget.embedded,
            selectedCategory: _selectedCategory,
            categories: _categories,
            allRules: _allMarketRules,
            onSearchChanged: (val) => setState(() => _searchKeyword = val),
            onSelectCategory: (cat) => setState(() => _selectedCategory = cat),
          ),
          MarketUpdateBanner(
            updatableCount: _updatableRules.length,
            isBatchUpdating: _isBatchUpdating,
            doneCount: _batchDone,
            totalCount: _batchTotal,
            onBatchUpdate: () => _handleBatchUpdate(_updatableRules),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredRules.isEmpty
                    ? MarketEmptyStateView(
                        hasConfiguredSource: _hasConfiguredSource,
                        hasAnyRemoteRules: _allMarketRules.isNotEmpty,
                        onManageSources: () {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const RuleSourcesSubpage()))
                              .then((_) => _loadMarketData(forceRefresh: true));
                        },
                      )
                    : ListView.separated(
                        padding: EdgeInsets.symmetric(horizontal: widget.embedded ? 10 : 16, vertical: 10),
                        itemCount: _filteredRules.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, idx) => _buildMarketCard(_filteredRules[idx]),
                      ),
          ),
        ],
      ],
    );

    if (widget.embedded) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 2),
            child: Row(
              children: [
                Icon(Icons.cloud_download_outlined, size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('规则仓库', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                ),
                ..._marketActions(context),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(appBar: AppBar(title: const Text('规则仓库'), actions: _marketActions(context)), body: body);
  }

  Widget _buildMarketCard(MarketRuleItem item) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isInstalled = _isItemInstalled(item);
    final hasUpdate = _hasItemUpdate(item);
    final canTriggerAction = (!isInstalled || hasUpdate) && _installingId == null;

    return TvFocusableCard(
      onTap: canTriggerAction ? () => _handleInstall(item) : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 290;
          final actionButton = _buildActionButton(item: item, isInstalled: isInstalled, hasUpdate: hasUpdate);
          final iconBox = Container(
            width: isNarrow ? 34 : 42,
            height: isNarrow ? 34 : 42,
            decoration: BoxDecoration(color: cs.primary.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
            child: Center(
              child: Text(
                item.category.trim().isNotEmpty ? item.category.trim().characters.first : '规',
                style: TextStyle(fontSize: isNarrow ? 15 : 18, fontWeight: FontWeight.bold, color: cs.primary),
              ),
            ),
          );
          final metaCol = Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(child: Text(item.title, style: TextStyle(fontSize: isNarrow ? 13.5 : 15, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(6)),
                    child: Text('v${item.version}', style: TextStyle(fontSize: 10.5, color: cs.onSecondaryContainer)),
                  ),
                ]),
                const SizedBox(height: 3),
                Text('作者: ${item.author} · 分类: ${item.category}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
            ),
          );

          return Container(
            padding: EdgeInsets.all(isNarrow ? 10 : 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.35),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.dividerColor.withOpacity(0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  iconBox,
                  SizedBox(width: isNarrow ? 8 : 12),
                  metaCol,
                  if (!isNarrow) ...[const SizedBox(width: 8), actionButton],
                ]),
                const SizedBox(height: 6),
                Text(item.description, style: TextStyle(fontSize: 12, color: theme.textTheme.bodyMedium?.color?.withOpacity(0.85), height: 1.35), maxLines: 2, overflow: TextOverflow.ellipsis),
                if (item.roles.isNotEmpty || item.isCapabilityBase) ...[
                  const SizedBox(height: 6),
                  MarketCapabilityTags(roles: item.roles, isCapabilityBase: item.isCapabilityBase),
                ],
                if (item.versions.length > 1 || isNarrow) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.versions.length > 1)
                        TextButton.icon(
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), minimumSize: const Size(0, 28)),
                          icon: const Icon(Icons.history_rounded, size: 15),
                          label: Text('历史版本 (${item.versions.length})', style: const TextStyle(fontSize: 11.5)),
                          onPressed: _installingId != null ? null : () => _pickAndInstallHistoryVersion(item),
                        ),
                      if (isNarrow) actionButton,
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionButton({required MarketRuleItem item, required bool isInstalled, required bool hasUpdate}) {
    if (_installingId == item.id) {
      return const SizedBox(width: 84, height: 34, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
    }
    if (hasUpdate) {
      return FilledButton.tonalIcon(
        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        icon: const Icon(Icons.system_update_alt_rounded, size: 16),
        onPressed: _installingId != null ? null : () => _handleInstall(item),
        label: const Text('更新'),
      );
    }

    if (isInstalled) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          disabledForegroundColor: Colors.green.withOpacity(0.75),
          side: BorderSide(color: Colors.green.withOpacity(0.35)),
        ),
        icon: Icon(Icons.check_circle_outline, size: 16, color: Colors.green.withOpacity(0.75)),
        label: const Text('已导入'),
        onPressed: null,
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

  Future<void> _pickAndInstallHistoryVersion(MarketRuleItem item) async {
    final installedVer = _installedMap[item.title]?.version ?? _installedInterfaces[item.id];
    final chosen = await MarketVersionHistorySheet.show(context, item: item, installedVersion: installedVer);
    if (chosen == null || !mounted) return;
    await _handleInstall(item.withVersionSnapshot(chosen), forceVersionInstall: true);
  }

  Future<void> _handleInstall(MarketRuleItem item, {bool forceVersionInstall = false}) async {
    final alreadyInstalled = _isItemInstalled(item);
    final hasUpdate = _hasItemUpdate(item);
    if (alreadyInstalled && !hasUpdate && !forceVersionInstall) return;
    PreImportGroupChoice? groupChoice;
    if (!alreadyInstalled && !item.isCapabilityBase) {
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
      final installedInterfaces = await MarketService.instance.getInstalledInterfaceVersions();
      final installedHashes = await MarketService.instance.getInstalledHashes();
      if (mounted) {
        setState(() {
          _installedMap = installed;
          _installedInterfaces = installedInterfaces;
          _installedHashes = installedHashes;
          _installingId = null;
        });
        if (item.isCapabilityBase) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已安装并注册能力底座「${importedRule.title}」（已隐身于小程序列表，可在侧边栏「能力底座」管理）')),
          );
          return;
        }
        final isSubRuleInjection = importedRule.title != item.title;
        await RuleImportPostPrompt.showAndMaybeOpen(
          context: context,
          importedRules: [importedRule],
          message: isSubRuleInjection
              ? '已将子规则「${item.title}」导入至主程序「${importedRule.title}」'
              : '成功导入小程序: ${importedRule.title}',
          onOpenRule: (rule) {
            if (!mounted) return;
            if (widget.embedded) {
              widget.onOpenRule?.call(rule);
            } else {
              Navigator.of(context).pop(rule);
            }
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
