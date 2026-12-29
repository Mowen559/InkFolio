import 'package:flutter/material.dart';
import '../../core/market/market_kit_fetcher.dart';
import '../../core/market/market_replaced_rule_cleanup.dart';
import '../../core/market/market_service.dart';
import '../kit/market_kit_banner_section.dart';
import '../../core/toolkits/capability_base_onboarding_service.dart';
import '../../domain/dsl/deep_app_onboarding_guide.dart';
import '../../domain/models/rule.dart';
import '../toolkits/capability_base_onboarding_dialog.dart';
import '../toolkits/pre_import_compatibility_guard.dart';
import 'market_top_filter_bar.dart';
import 'market/market_dependency_guard.dart';
import 'market/market_plaza_tab_view.dart';
import 'market/market_rule_card.dart';
import 'market_update_banner.dart';
import 'market_version_history_sheet.dart';
import 'rules/rule_import_group_selector.dart';
import 'rules/rule_import_post_prompt.dart';
import 'sync/rule_repo_settings_tile.dart';

/// 规则仓库展示作用域（用于将原单一「规则仓库」拆入「我的程序」与「能力底座」）
enum MarketRuleScope { all, apps, capabilities }

/// 规则仓库与生态市场中心 (MarketPage)
class MarketPage extends StatefulWidget {
  final String? initialCategory;
  final bool embedded;
  final MarketRuleScope scope;
  final bool hidePlazaTab;
  final bool hideSourceConfigButton;
  final String? embeddedTitle;
  final ValueChanged<HikerRule>? onOpenRule;

  const MarketPage({
    super.key,
    this.initialCategory,
    this.embedded = false,
    this.scope = MarketRuleScope.all,
    this.hidePlazaTab = false,
    this.hideSourceConfigButton = false,
    this.embeddedTitle,
    this.onOpenRule,
  });

  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage> {
  String _selectedCategory = '全部';
  String _searchKeyword = '';

  List<MarketRuleItem> _allMarketRules = [];
  List<MarketKitItem> _marketKits = [];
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
  ReplacedRuleCleanupPolicy _cleanupPolicy = ReplacedRuleCleanupPolicy.prompt;

  /// 按作用域过滤后的可见规则集合
  List<MarketRuleItem> get _scopedRules => switch (widget.scope) {
        MarketRuleScope.capabilities =>
          _allMarketRules.where((r) => r.isCapabilityBase).toList(),
        MarketRuleScope.apps =>
          _allMarketRules.where((r) => r.isVisibleInAppsMarket).toList(),
        MarketRuleScope.all => _allMarketRules,
      };

  /// 从远程市场返回的数据动态聚合分类，绝对不硬编码静态分类
  List<String> get _categories {
    final set = <String>{'全部'};
    for (final r in _scopedRules) {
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
          ? await MarketService.instance.fetchMarketRules(
              subscriptionUrl: activeUrl, forceRefresh: forceRefresh)
          : const <MarketRuleItem>[];
      final kits = (hasSource && widget.scope != MarketRuleScope.capabilities)
          ? await MarketKitFetcher.fetchActiveRepoKits(subscriptionUrl: activeUrl)
          : const <MarketKitItem>[];
      final installed = await MarketService.instance.getInstalledRuleMap();
      final installedInterfaces =
          await MarketService.instance.getInstalledInterfaceVersions();
      final installedHashes = await MarketService.instance.getInstalledHashes();
      final cleanupPolicy = await MarketReplacedRuleCleanup.loadPolicy();
      if (!mounted) return;
      setState(() {
        _hasConfiguredSource = hasSource;
        _allMarketRules = rules;
        _marketKits = kits;
        _installedMap = installed;
        _installedInterfaces = installedInterfaces;
        _installedHashes = installedHashes;
        _cleanupPolicy = cleanupPolicy;
        _isLoading = false;
        if (!_appliedInitialCategory && widget.initialCategory != null) {
          _selectedCategory =
              _resolveCategory(_categories, widget.initialCategory);
          _appliedInitialCategory = true;
        } else if (!_categories.contains(_selectedCategory)) {
          _selectedCategory = '全部';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _hasItemUpdate(MarketRuleItem item) =>
      MarketService.isRuleUpdateAvailable(
        item,
        installedMap: _installedMap,
        installedInterfaces: _installedInterfaces,
        installedHashes: _installedHashes,
      );

  bool _isItemInstalled(MarketRuleItem item) =>
      MarketService.findInstalledRule(item, _installedMap) != null ||
      _installedInterfaces.containsKey(item.id);

  List<MarketRuleItem> get _updatableRules =>
      _scopedRules.where(_hasItemUpdate).toList();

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
        final installedInterfaces =
            await MarketService.instance.getInstalledInterfaceVersions();
        final installedHashes =
            await MarketService.instance.getInstalledHashes();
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
    final filtered = _scopedRules.where((r) {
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

  void _openRepoSettings(BuildContext context) {
    Navigator.push(
            context, MaterialPageRoute(builder: (_) => const RuleRepoSettingsPage()))
        .then((_) => _loadMarketData(forceRefresh: true));
  }

  List<Widget> _marketActions(BuildContext context) => [
        if (!widget.hideSourceConfigButton) ...[
          PopupMenuButton<ReplacedRuleCleanupPolicy>(
            icon: const Icon(Icons.cleaning_services_outlined),
            tooltip: '旧规则清理策略',
            initialValue: _cleanupPolicy,
            onSelected: (policy) async {
              await MarketReplacedRuleCleanup.savePolicy(policy);
              if (!mounted) return;
              setState(() => _cleanupPolicy = policy);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已将旧规则清理策略设为「${policy.label}」')),
              );
            },
            itemBuilder: (_) => ReplacedRuleCleanupPolicy.values
                .map((p) => PopupMenuItem(
                      value: p,
                      child: Row(children: [
                        Icon(p == _cleanupPolicy ? Icons.check_rounded : Icons.circle_outlined, size: 16),
                        const SizedBox(width: 8),
                        Text(p == ReplacedRuleCleanupPolicy.prompt ? '${p.label}（默认）' : p.label),
                      ]),
                    ))
                .toList(),
          ),
          IconButton(
            icon: const Icon(Icons.source_outlined),
            tooltip: '管理规则仓库源',
            onPressed: () => _openRepoSettings(context),
          ),
        ],
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: '强制同步最新规则索引',
          onPressed: () => _loadMarketData(forceRefresh: true),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showPlazaSwitch = !widget.embedded && !widget.hidePlazaTab;
    final body = Column(
      children: [
        if (showPlazaSwitch)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                      value: 0,
                      label: Text('官方仓库'),
                      icon: Icon(Icons.inventory_2_outlined, size: 15)),
                  ButtonSegment(
                      value: 1,
                      label: Text('社区广场'),
                      icon: Icon(Icons.forum_outlined, size: 15)),
                ],
                selected: {_marketTab},
                onSelectionChanged: (v) => setState(() => _marketTab = v.first),
              ),
            ),
          ),
        if (showPlazaSwitch && _marketTab == 1)
          Expanded(
              child: MarketPlazaTabView(
                  embedded: widget.embedded, onOpenRule: widget.onOpenRule))
        else ...[
          MarketTopFilterBar(
            embedded: widget.embedded,
            selectedCategory: _selectedCategory,
            categories: _categories,
            allRules: _scopedRules,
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
          if (_marketKits.isNotEmpty)
            MarketKitBannerSection(
              kits: _marketKits,
              onKitApplied: () => _loadMarketData(forceRefresh: true),
            ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredRules.isEmpty
                    ? MarketEmptyStateView(
                        hasConfiguredSource: _hasConfiguredSource,
                        hasAnyRemoteRules: _scopedRules.isNotEmpty,
                        onManageSources: () => _openRepoSettings(context),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.symmetric(
                            horizontal: widget.embedded ? 10 : 16,
                            vertical: 10),
                        itemCount: _filteredRules.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, idx) {
                          final item = _filteredRules[idx];
                          return MarketRuleCard(
                            item: item,
                            isInstalled: _isItemInstalled(item),
                            hasUpdate: _hasItemUpdate(item),
                            isInstalling: _installingId == item.id,
                            busy: _installingId != null,
                            onInstall: () => _handleInstall(item),
                            onPickHistory: () =>
                                _pickAndInstallHistoryVersion(item),
                          );
                        },
                      ),
          ),
        ],
      ],
    );

    if (widget.embedded) {
      final headerTitle = widget.embeddedTitle ?? '规则仓库';
      if (headerTitle.isEmpty) return body;
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 2),
            child: Row(
              children: [
                Icon(Icons.cloud_download_outlined,
                    size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(headerTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w700)),
                ),
                ..._marketActions(context),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(
        appBar:
            AppBar(title: const Text('规则仓库'), actions: _marketActions(context)),
        body: body);
  }

  Future<void> _pickAndInstallHistoryVersion(MarketRuleItem item) async {
    final installedVer =
        _installedMap[item.title]?.version ?? _installedInterfaces[item.id];
    final chosen = await MarketVersionHistorySheet.show(context,
        item: item, installedVersion: installedVer);
    if (chosen == null || !mounted) return;
    await _handleInstall(item.withVersionSnapshot(chosen),
        forceVersionInstall: true);
  }

  Future<void> _handleInstall(MarketRuleItem item,
      {bool forceVersionInstall = false}) async {
    final alreadyInstalled = _isItemInstalled(item);
    final hasUpdate = _hasItemUpdate(item);
    if (alreadyInstalled && !hasUpdate && !forceVersionInstall) return;
    final compatOk =
        await PreImportCompatibilityGuard.confirmMarketInstall(context, item);
    if (!compatOk || !mounted) return;
    final depsReady = await MarketDependencyGuard.ensureInstalled(
      context, item: item, allMarketRules: _allMarketRules,
      onInstallDependency: (depItem) => MarketService.instance.installOrUpdateRule(depItem, setActive: false, useAutoGroupRecommendation: true),
    );
    if (!depsReady || !mounted) return;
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
      final replacedIds = MarketReplacedRuleCleanup.extractReplacedIds(
        item: item,
        rule: importedRule,
      );
      if (mounted && replacedIds.isNotEmpty) {
        await MarketReplacedRuleCleanup.handleAfterInstall(
          context,
          newRuleTitle: importedRule.title,
          newRuleId: importedRule.id,
          replacedIds: replacedIds,
        );
        final nextPolicy = await MarketReplacedRuleCleanup.loadPolicy();
        if (mounted) _cleanupPolicy = nextPolicy;
      }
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
          final guideVersion = DeepAppOnboardingGuide.versionFromSourceJson(importedRule.sourceJson);
          final shouldGuide = await CapabilityBaseOnboardingService.instance.shouldPromptAfterInstall(importedRule.id, guideVersion: guideVersion);
          if (shouldGuide && mounted) {
            await CapabilityBaseOnboardingDialog.show(
              context, capabilityKey: importedRule.id, title: importedRule.title, roles: item.roles, rule: importedRule,
              onOpenWorkbench: () {
                if (!mounted) return;
                widget.embedded ? widget.onOpenRule?.call(importedRule) : Navigator.of(context).pop(importedRule);
              },
            );
            return;
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已安装并注册能力底座「${importedRule.title}」（已隐身于小程序列表，可在侧边栏「能力底座」管理）')));
          }
          return;
        }
        final isSubRuleInjection = importedRule.title != item.title;
        await RuleImportPostPrompt.showAndMaybeOpen(
          context: context,
          importedRules: [importedRule],
          message: isSubRuleInjection ? '已将子规则「${item.title}」导入至主程序「${importedRule.title}」' : '成功导入小程序: ${importedRule.title}',
          onOpenRule: (rule) {
            if (!mounted) return;
            widget.embedded ? widget.onOpenRule?.call(rule) : Navigator.of(context).pop(rule);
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
