import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/engine/js_engine.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/router/hiker_action.dart';
import '../components/col_type_resolver.dart';
import '../components/adaptive_scaffold.dart';
import '../components/filter_bar.dart';
import 'rules_manager_page.dart';
import 'search_page.dart';
import 'sync_page.dart';
import 'favorites_history_page.dart';
import 'downloads_page.dart';
import 'market_page.dart';
import '../../core/sync/cloud_handoff_service.dart';

/// 海阔视界移动端核心主页 (全屏自适应响应式脚手架 + TV 空间寻焦)
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _currentNavIndex = 0;
  List<HikerRule> _rules = [];
  HikerRule? _currentRule;
  List<RuleItem> _items = [];
  bool _isLoading = true;
  String? _errorMessage;
  String _selectedFilterValue = '';

  HikerJsEngine? _jsEngine;

  @override
  void initState() {
    super.initState();
    _loadRulesAndInit();
    CloudHandoffService.instance.addListener(_onHandoffUpdate);
    CloudHandoffService.instance.checkLatestHandoff();
  }

  @override
  void dispose() {
    CloudHandoffService.instance.removeListener(_onHandoffUpdate);
    _jsEngine?.dispose();
    super.dispose();
  }

  void _onHandoffUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRulesAndInit() async {
    setState(() => _isLoading = true);
    final rules = await AppDatabase.instance.getAllRules();

    if (rules.isEmpty) {
      // 预置默认出厂规则《模板汇盒》
      final defaultRule = HikerRule(
        id: '1',
        title: '模板汇盒',
        author: '发飙涂鸦&',
        version: '2.0.0',
        url: 'hiker://empty##1',
        findRule: "js:\$.require('csdown')",
        pages: '[]',
      );
      await AppDatabase.instance.insertOrUpdateRule(defaultRule);
      _rules = [defaultRule];
    } else {
      _rules = rules;
    }

    _currentRule = _rules.first;
    _initCategorySelection();
    await _executeCurrentRule();
  }

  /// 根据当前规则声明的 class_name & class_url 动态提取分类，不声明则为空，绝不硬编码
  List<FilterOption> get _currentRuleFilterOptions {
    if (_currentRule == null) return [];
    final rawNames = _currentRule!.className?.trim() ?? '';
    final rawUrls = _currentRule!.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];

    final names = rawNames.split('&');
    final urls = rawUrls.split('&');
    final count = names.length < urls.length ? names.length : urls.length;
    if (count == 0) return [];

    return List.generate(count, (i) {
      return FilterOption(
        label: names[i].trim(),
        value: urls[i].trim(),
      );
    });
  }

  void _initCategorySelection() {
    final opts = _currentRuleFilterOptions;
    if (opts.isNotEmpty) {
      _selectedFilterValue = opts.first.value;
    } else {
      _selectedFilterValue = '';
    }
  }

  Future<void> _executeCurrentRule({String? filter}) async {
    if (_currentRule == null) return;

    final activeCate = filter ?? _selectedFilterValue;
    final cacheKey = '${_currentRule!.id}_$activeCate';

    // 1. SWR 零秒首帧直出：优先尝试命中本地 L1 快照，瞬间消除空白等待
    final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);
    bool hasRenderedFromCache = false;

    if (cachedRecord != null && cachedRecord['items_json'] != null) {
      try {
        final rawList =
            jsonDecode(cachedRecord['items_json'] as String) as List;
        final cachedItems = rawList
            .map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e)))
            .toList();

        if (cachedItems.isNotEmpty && mounted) {
          setState(() {
            _items = cachedItems;
            _isLoading = false; // 0ms 秒开直出！
            _errorMessage = null;
          });
          hasRenderedFromCache = true;
        }
      } catch (_) {}
    }

    if (!hasRenderedFromCache) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    _jsEngine?.dispose();
    _jsEngine = HikerJsEngine(rule: _currentRule!);

    // 2. 后台静默 Revalidate：异步发起规则沙箱解析与网络拉取
    try {
      String targetUrl = _currentRule!.url;

      // 遵循海阔规范：动态替换 fyclass 与 fypage 模板占位符
      if (activeCate.isNotEmpty && targetUrl.contains('fyclass')) {
        targetUrl = targetUrl.replaceAll('fyclass', activeCate);
      }
      targetUrl = targetUrl.replaceAll('fypage', '1');

      await _jsEngine!.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: activeCate,
      );

      final items = await _jsEngine!.executeHome();
      if (mounted) {
        setState(() {
          _items = items;
          _isLoading = false;
        });
      }

      // 异步存入 L1 缓存表供下次 0ms 瞬间直出
      final itemsJson = jsonEncode(items.map((e) => e.toJson()).toList());
      await AppDatabase.instance.saveRuleCache(
        cacheKey,
        _currentRule!.title,
        itemsJson,
      );
    } catch (e) {
      if (!hasRenderedFromCache) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  void _onFilterSelected(FilterOption option) {
    if (_selectedFilterValue == option.value) return;
    setState(() {
      _selectedFilterValue = option.value;
    });
    _executeCurrentRule(filter: option.value);
  }

  void _switchRule(HikerRule rule) {
    if (_currentRule?.id == rule.id) return;
    setState(() {
      _currentRule = rule;
      _initCategorySelection();
    });
    Navigator.of(context).maybePop(); // 关闭侧边栏
    _executeCurrentRule();
  }

  @override
  void dispose() {
    _jsEngine?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final destinations = [
      const AdaptiveNavigationItem(
        icon: Icons.home_outlined,
        selectedIcon: Icons.home,
        label: '主页',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.search_outlined,
        selectedIcon: Icons.search,
        label: '聚合搜索',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library,
        label: '收藏足迹',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.apps_outlined,
        selectedIcon: Icons.apps,
        label: '小程序',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.sync_outlined,
        selectedIcon: Icons.sync,
        label: '多端同步',
      ),
    ];

    Widget bodyWidget;
    switch (_currentNavIndex) {
      case 1:
        bodyWidget = SearchPage(rule: _currentRule);
        break;
      case 2:
        bodyWidget = const FavoritesHistoryPage();
        break;
      case 3:
        bodyWidget = const RulesManagerPage();
        break;
      case 4:
        bodyWidget = const SyncPage();
        break;
      case 0:
      default:
        bodyWidget = _buildHomePortal();
        break;
    }

    return AdaptiveScaffold(
      currentIndex: _currentNavIndex,
      onNavigationChanged: (idx) {
        setState(() => _currentNavIndex = idx);
        if (idx == 0 && _rules.isEmpty) {
          _loadRulesAndInit();
        }
      },
      destinations: destinations,
      appBar: _currentNavIndex == 0
          ? AppBar(
              title: Text(
                _currentRule?.title ?? '海阔视界',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.storefront_outlined),
                  tooltip: '规则市场',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const MarketPage()),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.download_for_offline_outlined),
                  tooltip: '离线缓存',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const DownloadsPage()),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.sync),
                  tooltip: '数据同步',
                  onPressed: () {
                    setState(() => _currentNavIndex = 4);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: '刷新',
                  onPressed: _executeCurrentRule,
                ),
              ],
            )
          : null,
      drawer: _currentNavIndex == 0 ? _buildDrawer() : null,
      body: bodyWidget,
    );
  }

  Widget _buildHomePortal() {
    if (_isLoading) {
      return Center(
        child: SpinKitFadingCircle(
          color: Theme.of(context).colorScheme.primary,
          size: 48,
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.orange),
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _executeCurrentRule,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_items.isEmpty) {
      return const Center(child: Text('暂无内容返回'));
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    final filterOptions = _currentRuleFilterOptions;

    // 60 栅格排版体系：在平板与 TV 大屏上自适应扩充
    return Column(
      children: [
        // 跨端秒级播放接力横幅 (最珍贵的云端资源用在刀刃上)
        _buildHandoffBanner(context),

        // 只有当前规则明确声明了 class_name / class_url 分类时，才动态渲染分类栏；未声明分类的规则完全不占空间
        if (filterOptions.isNotEmpty)
          FilterBar(
            options: filterOptions,
            selectedValue: _selectedFilterValue,
            onSelected: _onFilterSelected,
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(
                  horizontal: isTv ? 24 : 12, vertical: 8),
              child: StaggeredGrid.count(
                crossAxisCount: isTv ? 120 : (isExpanded ? 80 : 60),
                mainAxisSpacing: isTv ? 16 : 10,
                crossAxisSpacing: isTv ? 16 : 10,
                children: _items.map((item) {
                  // 大屏下自动等比换算 spanCount，避免卡片巨型化
                  int span = item.colType.spanCount;
                  if (isTv) {
                    span = (span * 2).clamp(20, 120);
                  } else if (isExpanded) {
                    span = ((span * 80) ~/ 60).clamp(20, 80);
                  }

                  return StaggeredGridTile.fit(
                    crossAxisCellCount: span,
                    child: ColTypeResolver.buildItemWidget(
                      context: context,
                      item: item,
                      onTap: () {
                        HikerActionDispatcher.dispatchClick(
                          context: context,
                          item: item,
                          rule: _currentRule!,
                          onVarChanged: (k, v) =>
                              AppDatabase.instance.putVar(k, v),
                          onRefresh: () =>
                              _executeCurrentRule(filter: _selectedFilterValue),
                          onPlayVideo: (url, title) {
                            Navigator.of(context).pushNamed(
                              '/player',
                              arguments: {
                                'videoUrl': url,
                                'title': title,
                                'ruleTitle': _currentRule?.title,
                                'detailUrl': item.url,
                              },
                            );
                          },
                        );
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDrawer() {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              child: const Row(
                children: [
                  Icon(Icons.widgets, size: 28),
                  SizedBox(width: 12),
                  Text(
                    '我的小程序',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _rules.length,
                itemBuilder: (ctx, index) {
                  final rule = _rules[index];
                  final isSelected = rule.id == _currentRule?.id;
                  return ListTile(
                    selected: isSelected,
                    leading: const Icon(Icons.extension_rounded),
                    title: Text(rule.title),
                    subtitle: Text(rule.author.isNotEmpty ? rule.author : 'v${rule.version}'),
                    onTap: () => _switchRule(rule),
                  );
                },
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: const Text('离线缓存中心'),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DownloadsPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('导入/管理小程序'),
              onTap: () {
                Navigator.of(context).pop();
                setState(() => _currentNavIndex = 3);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHandoffBanner(BuildContext context) {
    final pointer = CloudHandoffService.instance.activePointer;
    if (pointer == null) return const SizedBox.shrink();

    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.primary.withOpacity(0.16),
            theme.colorScheme.surfaceVariant.withOpacity(0.4),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.primary.withOpacity(0.3),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.phonelink_ring_rounded,
            color: theme.colorScheme.primary,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      '跨端接力 · 来自${pointer.deviceName}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      pointer.progressFormatted,
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.textTheme.bodySmall?.color?.withOpacity(0.7),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${pointer.seriesTitle} ${pointer.episodeTitle}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 16),
            label: const Text('接力续播'),
            onPressed: () {
              Navigator.of(context).pushNamed(
                '/player',
                arguments: {
                  'videoUrl': pointer.videoUrl,
                  'title': '${pointer.seriesTitle} - ${pointer.episodeTitle}',
                  'ruleTitle': pointer.ruleTitle,
                  'detailUrl': pointer.detailUrl,
                },
              );
            },
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            tooltip: '关闭提示',
            onPressed: () {
              CloudHandoffService.instance.dismissPointer();
            },
          ),
        ],
      ),
    );
  }
}
