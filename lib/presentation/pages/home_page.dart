import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule_item_filter.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/page_frame.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/engine/episode_cluster.dart';
import '../../core/engine/rule_execution_diagnostics.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/router/hiker_action.dart';
import '../../core/router/hiker_media_router.dart';
import '../components/col_type_resolver.dart';
import '../components/adaptive_scaffold.dart';
import '../components/filter_bar.dart';
import 'home/home_minus_one_drawer.dart';
import '../components/hiker_item_context_menu.dart';
import '../components/hiker_rich_text.dart';
import '../components/hiker_banner_carousel.dart';
import '../components/immersive_hero_layout.dart';
import '../components/tv_focusable_card.dart';
import 'rules_manager_page.dart';
import 'search_page.dart';
import 'sync_page.dart';
import 'favorites_history_page.dart';
import 'downloads_page.dart';
import 'market_page.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/config/app_settings.dart';
import '../../core/util/hiker_url_resolver.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../components/hiker_embedded_webview.dart';
import '../components/hiker_image.dart';

/// 海阔视界移动端核心主页
/// 100% 对齐 PC 桌面端架构设计：
/// 1. 【主视口页面转发与历史栈体系 (PageStack)】：在同一视口内平滑承载 home -> subpage / search / detail 的前进与后退；
/// 2. 【规则手风琴侧边栏 (HikerAccordionSidebar)】：支持规则搜索、类别筛选胶囊与手风琴分组折叠，宽屏常驻+窄屏抽屉；
/// 3. 【顶栏面包屑与返回导航】：栈顶层级指示（规则名 > 子页名），无缝原路退回并恢复滚动位置与分类；
/// 4. 【主搜索栏与快捷动作】：顶部大搜索框（带放大镜）、绿色选中分类胶囊（✓ 推荐）与翡翠绿竖条分段小标题（▌推荐）；
/// 5. 【系统物理返回键拦截 (PopScope)】：防止多层漫游时误退 App。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _currentNavIndex = 0;
  List<HikerRule> _rules = [];
  HikerRule? _currentRule;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingMore = false;
  int _currentPage = 1;
  bool _hasMore = true;
  String? _errorMessage;
  String _selectedFilterValue = '';
  Map<String, String> _selectedFilterMap = {};
  bool _isExecutingRule = false;
  int _executionEpoch = 0;
  bool _isAutoPaging = false;
  String? _activeExecutingRuleId;
  String? _activeExecutingCate;
  DateTime? _lastExecutionTime;
  bool _isCaptchaPrompting = false;
  String? _lastPromptedCaptchaHost;
  int _lastPromptedCaptchaTime = 0;
  bool _scrolledPastHero = false;

  /// 判断当前规则是否具备外壳自动分页能力 (url 或 classUrl 声明了 fypage 占位符)
  bool get _currentRuleSupportsPaging {
    final rule = _currentRule;
    if (rule == null) return false;
    final url = rule.url;
    if (url.contains('fypage')) return true;
    final classUrl = rule.classUrl ?? '';
    if (classUrl.contains('fypage')) return true;
    return false;
  }

  /// 从当前展示条目末尾智能识别是否存在规则自建的“下一页”分页按钮
  RuleItem? _findNextPageItem(List<RuleItem> items) {
    if (items.isEmpty) return null;
    final searchWindow = items.length > 8 ? items.sublist(items.length - 8) : items;
    for (final it in searchWindow.reversed) {
      final title = it.title.trim();
      final isPageButton = it.colType == ArticleColType.scrollButton ||
          it.colType == ArticleColType.flexButton ||
          it.colType == ArticleColType.text1 ||
          it.colType == ArticleColType.text2;
      if (isPageButton && (title.contains('下一页') || title.toLowerCase().contains('next page'))) {
        final url = (it.url ?? '').trim();
        if (url.isNotEmpty && url != 'hiker://empty') {
          return it;
        }
      }
    }
    return null;
  }

  // 主视口页面栈体系 (In-Viewport Forwarding)
  final List<PageFrame> _pageStack = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _homeSearchController = TextEditingController();
  late final AnimationController _minusOneController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  DateTime? _lastPopTime;
  HikerIsolateRunner? _jsEngine;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    _loadRulesAndInit();
    CloudHandoffService.instance.addListener(_onHandoffUpdate);
    CloudHandoffService.instance.checkLatestHandoff();
    RuleImportService.changeNotifier.addListener(_onRuleListChanged);
    AppSettings.instance.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      RuleClipboardDetector.instance.checkAndPrompt(context);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      RuleClipboardDetector.instance.checkAndPrompt(context);
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // 进入后台时主动清理脱离活跃视口的图片引用与内存兜底缓存，协助系统 GC，防止被低内存杀手 (LMK) 终止
      PaintingBinding.instance.imageCache.clearLiveImages();
      HikerImageFallbackFetcher.instance.clearMemory();
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    // 响应操作系统内存告急预警，主动清空图片缓存与内存字节
    PaintingBinding.instance.imageCache.clearLiveImages();
    PaintingBinding.instance.imageCache.clear();
    HikerImageFallbackFetcher.instance.clearMemory();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    final passedHero = _scrollController.position.pixels > 40.0;
    if (passedHero != _scrolledPastHero) {
      setState(() => _scrolledPastHero = passedHero);
    }

    if (_pageStack.length != 1 ||
        _isLoadingMore ||
        _isLoading ||
        _isExecutingRule ||
        _isAutoPaging ||
        _currentRule == null) {
      return;
    }

    final isNearBottom = _scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200;
    if (!isNearBottom) return;

    // 1. 原生 fypage 规则：外壳驱动自动分页
    if (_hasMore && _currentRuleSupportsPaging) {
      _loadMore();
      return;
    }

    // 2. 规则自建分页按钮 (如枫叶影院等小程序)：检测底部是否存在【下一页】按钮，自动流式触发
    if (_pageStack.isNotEmpty) {
      final currentItems = _pageStack.first.items;
      final nextPageItem = _findNextPageItem(currentItems);
      if (nextPageItem != null) {
        _triggerAutoNextPage(nextPageItem);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_onScroll);
    RuleImportService.changeNotifier.removeListener(_onRuleListChanged);
    CloudHandoffService.instance.removeListener(_onHandoffUpdate);
    AppSettings.instance.removeListener(_onSettingsChanged);
    _scrollController.dispose();
    _homeSearchController.dispose();
    _minusOneController.dispose();
    unawaited(_jsEngine?.dispatchLifecycleEvent('onClose'));
    _jsEngine?.dispose();
    super.dispose();
  }

  bool get _isMinusOneOpen => _minusOneController.value > 0.05;

  void _openMinusOnePanel() {
    _minusOneController.animateTo(1.0, curve: Curves.easeOutCubic);
  }

  void _closeMinusOnePanel() {
    _minusOneController.animateTo(0.0, curve: Curves.easeOutCubic);
  }

  void _toggleMinusOnePanel() {
    if (_isMinusOneOpen || _minusOneController.status == AnimationStatus.forward) {
      _closeMinusOnePanel();
    } else {
      _openMinusOnePanel();
    }
  }

  void _onHandoffUpdate() {
    if (mounted) setState(() {});
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _onRuleListChanged() {
    _refreshRulesList();
  }

  Future<void> _refreshRulesList() async {
    try {
      final dbRules = await AppDatabase.instance.getAllRules();
      final activeId = await AppDatabase.instance.getActiveRuleId();
      if (!mounted) return;
      setState(() {
        _rules = dbRules;
        if (activeId != null && _rules.any((r) => r.id == activeId)) {
          final target = _rules.firstWhere((r) => r.id == activeId);
          if (_currentRule?.id != target.id) {
            _currentRule = target;
            _initCategorySelection();
            _executeCurrentRule();
          }
        } else if (_currentRule == null || !_rules.any((r) => r.id == _currentRule?.id)) {
          if (_rules.isNotEmpty) {
            _currentRule = _rules.first;
            _initCategorySelection();
            _executeCurrentRule();
          } else {
            _currentRule = null;
            _pageStack.clear();
          }
        }
      });
    } catch (e) {
      debugPrint('[HomePage] _refreshRulesList error: $e');
    }
  }

  Future<void> _loadRulesAndInit() async {
    setState(() => _isLoading = true);
    try {
      // 1. 自动清理可能残留的旧版内置《模板汇盒》（遵循规范：零内置第三方规则）
      try {
        final builtin = await AppDatabase.instance.getRuleByTitle('模板汇盒');
        if (builtin != null && (builtin.url == 'hiker://empty##模板汇盒' || builtin.author == '官方精选')) {
          await AppDatabase.instance.deleteRule(builtin.id);
        }
      } catch (e) {
        debugPrint('[HomePage] 清理内置模板汇盒异常: $e');
      }

      final rules = await AppDatabase.instance.getAllRules();
      _rules = List<HikerRule>.from(rules);

      if (_rules.isNotEmpty) {
        final activeId = await AppDatabase.instance.getActiveRuleId();
        if (activeId != null && _rules.any((r) => r.id == activeId)) {
          _currentRule = _rules.firstWhere((r) => r.id == activeId);
        } else {
          _currentRule = _rules.first;
        }
        _initCategorySelection();
        await _executeCurrentRule();
      } else {
        _currentRule = null;
        if (mounted) {
          setState(() {
            _pageStack.clear();
            _isLoading = false;
          });
        }
      }
    } catch (e, stack) {
      debugPrint('_loadRulesAndInit error: $e\n$stack');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    } finally {
      // 避免在 _executeCurrentRule 仍在异步初始化沙箱时提前关闭 _isLoading，杜绝数据到达前闪现空状态
      if (mounted && _pageStack.isNotEmpty) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// 动态提取多维度分类 (支持海阔新式 @@ 规范与传统 area/year/sort 字段规范)
  List<FilterDimension> get _currentRuleFilterDimensions {
    if (_currentRule == null) return [];
    final rawNames = _currentRule!.className?.trim() ?? '';
    final rawUrls = _currentRule!.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];
    if (rawNames.contains('@@') || rawUrls.contains('@@')) {
      return FilterDimension.parseHikerDimensions(rawNames, rawUrls);
    }

    // 传统海阔多维筛选解析 (支持 source_json 中的 area_name/year_name/sort_name)
    if (_currentRule!.sourceJson != null && _currentRule!.sourceJson!.isNotEmpty) {
      try {
        final rawMap = jsonDecode(_currentRule!.sourceJson!) as Map<String, dynamic>;
        final areaName = rawMap['area_name']?.toString().trim();
        final areaUrl = rawMap['area_url']?.toString().trim();
        final yearName = rawMap['year_name']?.toString().trim();
        final yearUrl = rawMap['year_url']?.toString().trim();
        final sortName = rawMap['sort_name']?.toString().trim();
        final sortUrl = rawMap['sort_url']?.toString().trim();

        final hasArea = areaName != null && areaName.isNotEmpty && areaUrl != null && areaUrl.isNotEmpty;
        final hasYear = yearName != null && yearName.isNotEmpty && yearUrl != null && yearUrl.isNotEmpty;
        final hasSort = sortName != null && sortName.isNotEmpty && sortUrl != null && sortUrl.isNotEmpty;

        if (hasArea || hasYear || hasSort) {
          return FilterDimension.parseClassicDimensions(
            classNames: rawNames,
            classUrls: rawUrls,
            areaNames: areaName,
            areaUrls: areaUrl,
            yearNames: yearName,
            yearUrls: yearUrl,
            sortNames: sortName,
            sortUrls: sortUrl,
          );
        }
      } catch (_) {}
    }

    return [];
  }

  /// 动态提取单维度分类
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
    final dims = _currentRuleFilterDimensions;
    if (dims.isNotEmpty) {
      _selectedFilterMap = {};
      for (final dim in dims) {
        if (dim.options.isNotEmpty) {
          _selectedFilterMap[dim.key] = dim.options.first.value;
        }
      }
      _selectedFilterValue = dims.map((d) => _selectedFilterMap[d.key] ?? '').join('*');
    } else {
      final opts = _currentRuleFilterOptions;
      if (opts.isNotEmpty) {
        _selectedFilterValue = opts.first.value;
      } else {
        _selectedFilterValue = '';
      }
      _selectedFilterMap.clear();
    }
  }

  /// 规则首页执行与加载 (构建或重置栈底首页栈帧)
  Future<void> _executeCurrentRule({
    String? filter,
    bool forceRefresh = false,
    bool isUserInitiated = true,
  }) async {
    final targetRule = _currentRule;
    if (targetRule == null) return;

    final activeCate = filter ?? _selectedFilterValue;
    final now = DateTime.now();

    // 1. 防高频狂点抖动（300ms 快速节流保护）
    if (_lastExecutionTime != null && now.difference(_lastExecutionTime!).inMilliseconds < 300) {
      if (_activeExecutingRuleId == targetRule.id && _activeExecutingCate == activeCate) {
        debugPrint('[HomePage][${targetRule.title}] 触发过于频繁 (<300ms)，忽略重复连击');
        return;
      }
    }

    // 2. 在途请求保护：如果同一个规则相同分类下正在执行中，且非主动强制刷新，复用当前在途请求，避免自毁
    if (_isExecutingRule && !forceRefresh && _activeExecutingRuleId == targetRule.id && _activeExecutingCate == activeCate) {
      debugPrint('[HomePage][${targetRule.title}] 规则请求已在在途队列中，复用执行，避免重复打断');
      return;
    }

    _lastExecutionTime = now;
    _activeExecutingRuleId = targetRule.id;
    _activeExecutingCate = activeCate;
    final int myEpoch = ++_executionEpoch;
    _isExecutingRule = true;

    final cacheKey = '${targetRule.id}_$activeCate';
    final ruleFingerprint = targetRule.computeFingerprint();

    // 1. SWR 零秒首帧直出 (携带规则指纹，规则源码/版本变更时旧缓存自动失效)
    bool hasRenderedFromCache = false;
    if (!forceRefresh) {
      final cachedRecord = await AppDatabase.instance.getRuleCache(
        cacheKey,
        expectedFingerprint: ruleFingerprint,
      );
      if (myEpoch != _executionEpoch || !mounted) return;
      if (cachedRecord != null && cachedRecord['items_json'] != null) {
        try {
          final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
          final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
          final hasTransient = cachedItems.any((it) =>
              it.title.contains('秒后继续') ||
              it.url == 'toast://请认真阅读以上内容' ||
              it.title.contains('规则执行异常') ||
              it.title == '暂无内容' ||
              it.title.contains('Python 爬虫执行失败') ||
              it.title.contains('运行异常'));
          // 污染缓存检测：若缓存内出现多个重复的 input 控件，说明此前被旧版本错误的触底加载追加污染，必须立即清除
          final duplicateInputs = cachedItems.where((it) => it.colType == ArticleColType.input).length > 1;
          if (hasTransient || duplicateInputs) {
            await AppDatabase.instance.clearRuleCache(cacheKey);
          } else if (cachedItems.isNotEmpty && mounted) {
            setState(() {
              _currentPage = 1;
              _hasMore = true;
              _setOrUpdateHomeFrame(cachedItems, activeCate);
              _isLoading = false;
              _errorMessage = null;
            });
            hasRenderedFromCache = true;
          }
        } catch (_) {}
      }
    }

    if (myEpoch != _executionEpoch || !mounted) return;

    final hasExistingContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;

    if (!hasRenderedFromCache) {
      setState(() {
        if (hasExistingContent) {
          _isRefreshing = true;
        } else {
          _isLoading = true;
        }
        _errorMessage = null;
      });
    }

    if (forceRefresh) {
      unawaited(_jsEngine?.dispatchLifecycleEvent('onRefresh'));
    } else {
      unawaited(_jsEngine?.dispatchLifecycleEvent('onClose'));
    }
    _jsEngine?.dispose();

    final engine = HikerIsolateRunner(rule: targetRule);
    _jsEngine = engine;

    // 挂载动态 UI 操作与页面刷新回调
    engine.onInitialResult = (initialItems) {
      if (mounted && myEpoch == _executionEpoch) {
        setState(() {
          _currentPage = 1;
          _hasMore = true;
          _setOrUpdateHomeFrame(initialItems, activeCate);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    engine.onUiAction = (action) {
      if (mounted && myEpoch == _executionEpoch && _pageStack.isNotEmpty) {
        final currentItems = _pageStack.last.items;
        final updatedItems = HikerUiActions.applyActions(currentItems, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updatedItems);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    engine.onRefresh = () {
      if (!mounted || myEpoch != _executionEpoch) return;
      // 核心防重入：使用 addPostFrameCallback 延迟调度，
      // 且严格检查 !_isExecutingRule，彻底杜绝在上一轮 JS 执行中心跳重入打断自身导致 0xC0000374 STATUS_HEAP_CORRUPTION 堆损坏闪退
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isExecutingRule && myEpoch == _executionEpoch) {
          _executeCurrentRule(
            filter: _selectedFilterValue,
            forceRefresh: true,
            isUserInitiated: false,
          );
        }
      });
    };

    // 2. 异步沙箱执行
    try {
      String defaultCate = '';
      if (targetRule.classUrl != null && targetRule.classUrl!.isNotEmpty) {
        final parts = targetRule.classUrl!.split('@@')[0].split('&');
        if (parts.isNotEmpty) {
          defaultCate = parts[0].trim();
        }
      }
      final filterSelection = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: activeCate,
        selectedMap: (filter == null || filter == _selectedFilterValue)
            ? _selectedFilterMap
            : const {},
        defaultCategory: defaultCate,
      );

      final targetUrl = HikerUrlResolver.resolveHikerUrl(
        targetRule.url,
        page: 1,
        category: filterSelection.category,
        allFilter: filterSelection.allFilter,
        defaultCategory: defaultCate,
        extraParams: filterSelection.extraParams,
      );

      debugPrint('[HomePage][${targetRule.title}] activeCate: "$activeCate", primaryCate: "${filterSelection.category}", extra: ${filterSelection.extraParams}, targetUrl: "$targetUrl"');

      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: filterSelection.category,
      );

      if (myEpoch != _executionEpoch || !mounted) {
        debugPrint('[HomePage][Epoch $myEpoch] 沙箱初始化后被新 Epoch $_executionEpoch 取消');
        return;
      }

      final items = await engine.executeHome();
      if (myEpoch != _executionEpoch || !mounted) {
        debugPrint('[HomePage][Epoch $myEpoch] 规则执行后被新 Epoch $_executionEpoch 取消');
        return;
      }

      // 核心防护：若本次异步执行返回了空条目，优先尝试使用历史有效 L1 缓存兜底自愈，杜绝降级为空白
      if (items.isEmpty) {
        if (engine.detectedCaptchaUrl != null && engine.detectedCaptchaUrl!.isNotEmpty) {
          _checkAndAutoPromptCaptcha(targetRule, items, engine.detectedCaptchaUrl);
        }
        final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);
        if (cachedRecord != null && cachedRecord['items_json'] != null) {
          try {
            final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
            final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
            if (cachedItems.isNotEmpty && mounted) {
              setState(() {
                _currentPage = 1;
                _hasMore = true;
                _setOrUpdateHomeFrame(cachedItems, activeCate);
                _isLoading = false;
                _isRefreshing = false;
              });
              debugPrint('[HomePage][${targetRule.title}] 规则返回空列表，已自动使用历史有效 L1 缓存兜底自愈');
              return;
            }
          } catch (_) {}
        }
        if (hasExistingContent) {
          debugPrint('[HomePage][${targetRule.title}] 本次执行返回空列表，保留已有视图内容避免误判空数据');
          setState(() {
            _isLoading = false;
            _isRefreshing = false;
          });
          return;
        }
      }

      setState(() {
        _currentPage = 1;
        _hasMore = true;
        _setOrUpdateHomeFrame(items, activeCate);
        _isLoading = false;
        _isRefreshing = false;
      });
      debugPrint('[HomePage][Epoch $myEpoch][${targetRule.title}] 规则执行成功完成，渲染 ${items.length} 个条目');

      // 仅当条目为稳定内容且非空时存入 L1 缓存表供下次 0ms 瞬间直出 (附带规则内容指纹)
      final currentSnapshot = _pageStack.isNotEmpty ? _pageStack.first.items : items;
      final isTransientNotice = currentSnapshot.any((it) =>
          it.title.contains('秒后继续') ||
          it.url == 'toast://请认真阅读以上内容' ||
          it.title.contains('规则执行异常') ||
          it.title == '暂无内容' ||
          it.title.contains('Python 爬虫执行失败') ||
          it.title.contains('运行异常'));
      if (currentSnapshot.isNotEmpty && !isTransientNotice) {
        final itemsJson = jsonEncode(currentSnapshot.map((e) => e.toJson()).toList());
        unawaited(() async {
          try {
            await AppDatabase.instance.saveRuleCache(
              cacheKey,
              targetRule.title,
              itemsJson,
              fingerprint: ruleFingerprint,
            );
          } catch (cacheErr) {
            debugPrint('[HomePage] 写入 L1 缓存异常 (静默降级，不阻断主链路): $cacheErr');
          }
        }());
      }

      // 方案 1：透明安全过盾自愈（若遇到 WAF 盾或人机验证码，自动唤起过盾半屏浮层，过盾后秒关并自动重发刷新）
      _checkAndAutoPromptCaptcha(targetRule, items, engine.detectedCaptchaUrl);
    } catch (e) {
      if (engine.detectedCaptchaUrl != null && engine.detectedCaptchaUrl!.isNotEmpty) {
        _checkAndAutoPromptCaptcha(targetRule, const [], engine.detectedCaptchaUrl);
      }
      if (!hasRenderedFromCache && mounted && myEpoch == _executionEpoch) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
          _isRefreshing = false;
        });
      } else if (hasRenderedFromCache && mounted && myEpoch == _executionEpoch) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
        debugPrint('[HomePage][${targetRule.title}] SWR 后台异步更新异常: $e');
        try {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('后台更新未完成 ($e)，当前展示本地快照'),
              duration: const Duration(seconds: 3),
              action: SnackBarAction(
                label: '重试',
                onPressed: () => _executeCurrentRule(forceRefresh: true),
              ),
            ),
          );
        } catch (_) {}
      }
    } finally {
      _isExecutingRule = false;
      _activeExecutingRuleId = null;
      _activeExecutingCate = null;
      if (myEpoch != _executionEpoch) {
        engine.dispose();
      }
    }
  }

  /// 设置或就地刷新栈底首页栈帧
  void _setOrUpdateHomeFrame(List<RuleItem> items, String activeCate) {
    final homeFrame = PageFrame(
      sessionId: 'home_${_currentRule!.id}',
      rule: _currentRule!,
      entry: 'home',
      targetUrl: _currentRule!.url,
      pageTitle: _currentRule!.title,
      items: items,
      selectedCategory: activeCate,
      pageParams: _jsEngine?.rule.id == _currentRule?.id
          ? _jsEngine?.pageParams
          : null,
    );

    if (_pageStack.isEmpty) {
      _pageStack.add(homeFrame);
    } else {
      _pageStack[0] = homeFrame;
    }
  }

  /// 海阔规范分页加载更多 (滚动触底触发)
  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore || !_currentRuleSupportsPaging || _currentRule == null || _pageStack.isEmpty) return;

    final targetFrame = _pageStack.first;
    final nextPage = _currentPage + 1;
    setState(() => _isLoadingMore = true);

    try {
      final activeCate = _selectedFilterValue;
      String defaultCate = '';
      if (_currentRule!.classUrl != null && _currentRule!.classUrl!.isNotEmpty) {
        final parts = _currentRule!.classUrl!.split('@@')[0].split('&');
        if (parts.isNotEmpty) {
          defaultCate = parts[0].trim();
        }
      }
      final filterSelection = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: activeCate,
        selectedMap: _selectedFilterMap,
        defaultCategory: defaultCate,
      );
      final targetUrl = HikerUrlResolver.resolveHikerUrl(
        _currentRule!.url,
        page: nextPage,
        category: filterSelection.category,
        allFilter: filterSelection.allFilter,
        defaultCategory: defaultCate,
        extraParams: filterSelection.extraParams,
      );

      final nextItems = await HikerIsolateRunner.execute(
        rule: _currentRule!,
        currentUrl: targetUrl,
        page: nextPage,
        input: targetUrl,
        myCate: filterSelection.category,
        initialPageParams: targetFrame.pageParams,
      );

      if (mounted) {
        if (nextItems.isEmpty) {
          setState(() => _hasMore = false);
          return;
        }

        // 关键守卫 1：翻页加载更多数据时，必须剔除第二页中重复返回的头部控制型与排版条目
        final filteredNextItems = nextItems.where((it) {
          final isHeaderControl = it.colType == ArticleColType.scrollButton ||
              it.colType == ArticleColType.flexButton ||
              it.colType == ArticleColType.input ||
              it.colType == ArticleColType.x5WebviewSingle;
          return !isHeaderControl;
        }).toList();

        // 关键守卫 2：基于非空 url 与 title 双指纹去重，防止分页交界处重复渲染相同卡片
        final existingKeys = targetFrame.items
            .map((e) => '${e.title}_${e.url ?? ""}')
            .toSet();
        final deduplicated = filteredNextItems
            .where((it) => !existingKeys.contains('${it.title}_${it.url ?? ""}'))
            .toList();

        // 关键守卫 3：熔断检测。如果去重后没有任何新的实际内容卡片，说明规则不支持继续翻页或已到末页
        final hasSubstantiveNewItems = deduplicated.any((it) =>
            it.colType != ArticleColType.line &&
            it.colType != ArticleColType.lineBlank &&
            it.colType != ArticleColType.blankBlock &&
            it.colType != ArticleColType.bigBlankBlock);

        if (deduplicated.isEmpty || !hasSubstantiveNewItems) {
          setState(() => _hasMore = false);
          return;
        }

        setState(() {
          _currentPage = nextPage;
          final combined = List<RuleItem>.from(targetFrame.items)..addAll(deduplicated);
          _pageStack[0] = targetFrame.copyWith(items: combined);
        });
      }
    } catch (e) {
      debugPrint('[HomePage] _loadMore error: $e');
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  /// 触底自动触发规则自建的“下一页”分页按钮 (流式无感衔接，100% 保持第一页并真正追加新一页)
  Future<void> _triggerAutoNextPage(RuleItem nextPageItem) async {
    if (_isAutoPaging || _isLoadingMore || _isExecutingRule || _pageStack.isEmpty) return;
    _isAutoPaging = true;
    setState(() => _isLoadingMore = true);

    try {
      final targetFrame = _pageStack.last;
      final currentTargetUrl = targetFrame.targetUrl;

      // 1. 静默触发下一页脚本：更新沙箱与持久化层中的分页变量 (例如 putMyVar('fy_p_nav', 1))
      // 传入空 onRefresh，严禁触发全局整页刷新覆盖！
      await HikerActionDispatcher.dispatchClick(
        context: context,
        item: nextPageItem,
        rule: _currentRule!,
        onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
        onRefresh: () {
          // 留空：由本流式追加管线全权接管，绝不走全局整页刷新覆盖原有数据
        },
        onPlayVideo: (v, t) => _handlePlayMedia(v, t),
        currentUrl: currentTargetUrl,
        currentItems: _pageStack.last.items,
      );

      final nextEngine = HikerIsolateRunner(rule: _currentRule!);
      List<RuleItem> nextItems = [];
      try {
        await nextEngine.initSandbox(
          currentUrl: currentTargetUrl,
          page: 1,
          input: currentTargetUrl,
          myCate: targetFrame.selectedCategory ?? _selectedFilterValue,
          initialPageParams: targetFrame.pageParams,
        );
        if (targetFrame.entry == 'home') {
          nextItems = await nextEngine.executeHome();
        } else if (targetFrame.entry == 'subpage' && targetFrame.subpagePath != null) {
          final code = await nextEngine.getSubPageRule(targetFrame.subpagePath!);
          if (code != null && code.isNotEmpty) {
            nextItems = await nextEngine.executeCode(code);
          }
        }
      } finally {
        nextEngine.dispose();
      }

      if (mounted && nextItems.isNotEmpty && _pageStack.isNotEmpty && _pageStack.last.sessionId == targetFrame.sessionId) {
        // A. 过滤掉第二页头部重复的导航分类胶囊与搜索框
        final newBodyItems = nextItems.where((it) {
          final isHeaderControl = (it.colType == ArticleColType.scrollButton && !it.title.contains('页')) ||
              it.colType == ArticleColType.input;
          return !isHeaderControl;
        }).toList();

        // B. 从现有列表中移除旧列表末尾的分页按钮（“下一页 ›”、“‹ 上一页”）
        final existingList = List<RuleItem>.from(targetFrame.items);
        existingList.removeWhere((it) {
          final isPager = (it.colType == ArticleColType.scrollButton ||
                  it.colType == ArticleColType.flexButton ||
                  it.colType == ArticleColType.text1 ||
                  it.colType == ArticleColType.text2) &&
              (it.title.contains('下一页') || it.title.contains('上一页'));
          return isPager;
        });

        // C. 双指纹去重（针对影视卡片），确保不出现完全相同的卡片
        final existingKeys = existingList
            .where((e) => e.colType.name.startsWith('movie') || e.colType.name.startsWith('card') || e.colType.name.startsWith('pic'))
            .map((e) => '${e.title}_${e.url ?? ""}')
            .toSet();

        final deduplicatedNew = newBodyItems.where((it) {
          if (it.colType.name.startsWith('movie') || it.colType.name.startsWith('card') || it.colType.name.startsWith('pic')) {
            return !existingKeys.contains('${it.title}_${it.url ?? ""}');
          }
          return true; // 分段标题（如“▍电视剧第 2 页”）和新分页条保留
        }).toList();

        final itemsToAdd = deduplicatedNew.isNotEmpty ? deduplicatedNew : newBodyItems;
        final combined = existingList..addAll(itemsToAdd);

        setState(() {
          final lastIdx = _pageStack.length - 1;
          _pageStack[lastIdx] = targetFrame.copyWith(items: combined);
        });
      }
    } catch (e) {
      debugPrint('[HomePage] _triggerAutoNextPage error: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoadingMore = false);
      }
      Future.delayed(const Duration(milliseconds: 1000), () {
        if (mounted) _isAutoPaging = false;
      });
    }
  }

  /// 长按条目弹出海阔标准操作菜单 (支持规则 extra.longClick 自定义动作 + 通用操作)
  void _showItemContextMenu(RuleItem item) {
    HikerItemContextMenu.show(
      context: context,
      item: item,
      rule: _currentRule,
      onExecuteAction: _handleItemTap,
    );
  }

  void _onFilterSelected(FilterOption option) {
    if (_selectedFilterValue == option.value) return;
    setState(() {
      _selectedFilterValue = option.value;
      _isRefreshing = true;
    });
    _executeCurrentRule(filter: option.value);
  }

  void _onMultiFilterChanged(Map<String, String> values) {
    final dims = _currentRuleFilterDimensions;
    final combined = dims.map((d) => values[d.key] ?? '').join('*');
    if (_selectedFilterValue == combined) return;
    setState(() {
      _selectedFilterMap = Map.from(values);
      _selectedFilterValue = combined;
      _isRefreshing = true;
    });
    _executeCurrentRule(filter: combined);
  }

  void _switchRule(HikerRule rule) {
    final isSameRule = _currentRule?.id == rule.id;
    final hasValidContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;

    // 核心自愈：若当前规则已展示正常内容且在首页栈内，重复点击直接忽略
    if (isSameRule && _pageStack.length <= 1 && hasValidContent) {
      return;
    }

    // 若重复点击同一个规则且当前正在加载中，保护在途请求，避免连击打断
    if (isSameRule && _isExecutingRule) {
      debugPrint('[HomePage][${rule.title}] 正在加载中，保护在途请求，跳过重复点击');
      return;
    }

    AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _currentRule = rule;
      _currentPage = 1;
      _isLoading = true;
      _errorMessage = null;
      _homeSearchController.clear();
      // 只有在切换到不同规则时才清空整个栈；同规则自愈重试时保留已有结构，通过刷新指示器平滑过渡
      if (!isSameRule) {
        _pageStack.clear();
        // 核心性能与 GC 治理：切换不同小程序时，主动断开旧列表图片的脱机缓存强引用，协助垃圾回收
        PaintingBinding.instance.imageCache.clearLiveImages();
        HikerImageFallbackFetcher.instance.clearMemory();
      } else {
        while (_pageStack.length > 1) {
          _pageStack.removeLast();
        }
      }
      _initCategorySelection();
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    _executeCurrentRule(forceRefresh: false);
  }

  // =========================================================================
  // --- 主视口页面转发与栈帧流转控制器 (In-Viewport Forwarding) ---
  // =========================================================================

  /// 转发至子页面 (hiker://page/{path})
  Future<void> _forwardToSubpage(RuleItem item, String path, String targetUrl, {String? inlineRule}) async {
    if (_currentRule == null) return;

    // 记录上一栈帧的滚动位置
    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
        scrollOffset: _scrollController.offset,
      );
    }

    String effectiveTargetUrl = targetUrl;
    String? effectiveInlineRule = inlineRule;
    if (effectiveTargetUrl.contains('@rule=')) {
      final parts = effectiveTargetUrl.split('@rule=');
      effectiveTargetUrl = parts[0].trim();
      if ((effectiveInlineRule == null || effectiveInlineRule.isEmpty) && parts.length > 1) {
        effectiveInlineRule = parts.sublist(1).join('@rule=').trim();
      }
    }

    final inheritedParams = _pageStack.isNotEmpty ? _pageStack.last.pageParams : null;
    final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveTargetUrl, inheritedParams);

    final pageTitle = item.title.isNotEmpty ? item.title : path;
    final subpageFrame = PageFrame(
      sessionId: 'subpage_${DateTime.now().millisecondsSinceEpoch}',
      rule: _currentRule!,
      entry: 'subpage',
      targetUrl: effectiveTargetUrl,
      inlineRule: effectiveInlineRule,
      pageTitle: pageTitle,
      subpagePath: path,
      parentItem: item,
      pageParams: pageParams,
      items: const [],
      isLoading: true,
    );

    setState(() {
      _pageStack.add(subpageFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    // 独立沙箱执行子页面规则
    final engine = HikerIsolateRunner(rule: _currentRule!);
    engine.onPageTitleChanged = (newTitle) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(pageTitle: newTitle);
        });
      }
    };
    engine.onInitialResult = (initialItems) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        final displayable = RuleItemFilter.filterDisplayItems(
          items: initialItems,
          isRootHome: false,
          hideRuleSearch: AppSettings.instance.hideRuleSearchInput,
          entry: 'subpage',
          path: subpageFrame.subpagePath,
        );
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: initialItems,
            isLoading: displayable.isEmpty,
          );
          if (displayable.isNotEmpty) {
            _isLoading = false;
          }
        });
      }
    };
    engine.onRefresh = () {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        _refreshSubpageFrame(_pageStack.last);
      }
    };
    engine.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
        });
      }
    };
    engine.onBack = (refresh) {
      if (mounted && _pageStack.length > 1) {
        _popFrame();
        if (refresh) _refreshCurrentFrame();
      }
    };

    try {
      await engine.initSandbox(
        currentUrl: effectiveTargetUrl,
        page: 1,
        input: effectiveTargetUrl,
        initialPageParams: pageParams,
      );

      String code = '';
      if (effectiveInlineRule != null && effectiveInlineRule.trim().isNotEmpty) {
        code = HikerJsEngine.cleanJsCodePrefix(effectiveInlineRule);
      }

      if (code.isEmpty) {
        final subPageInfo = (await engine.getSubPage(path));
        code = subPageInfo?['rule']?.toString() ?? (await engine.getSubPageRule(path)) ?? '';
      }
      if (code.isEmpty && _currentRule!.pages != null) {
        try {
          final pagesList = jsonDecode(_currentRule!.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map && (p['path'] == path || p['name'] == path)) {
                code = p['rule']?.toString() ?? '';
                break;
              }
            }
          }
        } catch (_) {}
      }

      if (code.isEmpty) {
        throw Exception('子页面 [$path] 未配置执行脚本');
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        final currentItems = _pageStack.last.items;
        final finalItems = currentItems.isNotEmpty ? currentItems : resultItems;
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: finalItems,
            pageParams: engine.pageParams,
            isLoading: false,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 转发至影视二级详情选集页 (Detail In-Viewport)
  Future<void> _forwardToDetail(RuleItem item, String targetUrl, {String? inlineRule}) async {
    if (_currentRule == null) return;

    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
        scrollOffset: _scrollController.offset,
      );
    }

    String effectiveTargetUrl = targetUrl;
    String? effectiveInlineRule = inlineRule;
    if (effectiveTargetUrl.contains('@rule=')) {
      final parts = effectiveTargetUrl.split('@rule=');
      effectiveTargetUrl = parts[0].trim();
      if ((effectiveInlineRule == null || effectiveInlineRule.isEmpty) && parts.length > 1) {
        effectiveInlineRule = parts.sublist(1).join('@rule=').trim();
      }
    }

    final inheritedParams = _pageStack.isNotEmpty ? _pageStack.last.pageParams : null;
    final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveTargetUrl, inheritedParams);

    final detailFrame = PageFrame(
      sessionId: 'detail_${DateTime.now().millisecondsSinceEpoch}',
      rule: _currentRule!,
      entry: 'detail',
      targetUrl: effectiveTargetUrl,
      inlineRule: effectiveInlineRule,
      pageTitle: item.title,
      parentItem: item,
      pageParams: pageParams,
      items: const [],
      isLoading: true,
    );

    setState(() {
      _pageStack.add(detailFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerIsolateRunner(rule: _currentRule!);
    engine.onPageTitleChanged = (newTitle) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(pageTitle: newTitle);
        });
      }
    };
    engine.onInitialResult = (initialItems) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        final displayable = RuleItemFilter.filterDisplayItems(
          items: initialItems,
          isRootHome: false,
          hideRuleSearch: AppSettings.instance.hideRuleSearchInput,
          entry: 'detail',
        );
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: initialItems,
            isLoading: displayable.isEmpty,
          );
          if (displayable.isNotEmpty) {
            _isLoading = false;
          }
        });
      }
    };
    engine.onRefresh = () {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        _refreshDetailFrame(_pageStack.last);
      }
    };
    engine.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
        });
      }
    };
    engine.onBack = (refresh) {
      if (mounted && _pageStack.length > 1) {
        _popFrame();
        if (refresh) _refreshCurrentFrame();
      }
    };

    try {
      await engine.initSandbox(
        currentUrl: effectiveTargetUrl,
        page: 1,
        input: effectiveTargetUrl,
        initialPageParams: pageParams,
      );

      String code = '';
      if (effectiveInlineRule != null && effectiveInlineRule.trim().isNotEmpty) {
        code = HikerJsEngine.cleanJsCodePrefix(effectiveInlineRule);
      }

      if (code.isEmpty && effectiveTargetUrl.startsWith('hiker://page/')) {
        final path = effectiveTargetUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
        code = (await engine.getSubPageRule(path)) ?? '';
      }
      if (code.isEmpty) {
        code = _currentRule!.detailFindRule ?? '';
      }
      if (code.isEmpty) {
        code = (await engine.getSubPageRule('erji')) ?? (await engine.getSubPageRule('二级')) ?? (await engine.getSubPageRule('detail')) ?? '';
      }
      if (code.isEmpty && _currentRule!.pages != null) {
        try {
          final pagesList = jsonDecode(_currentRule!.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map) {
                final pName = p['name']?.toString() ?? '';
                final pPath = p['path']?.toString() ?? '';
                if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
                  code = p['rule']?.toString() ?? '';
                  if (code.isNotEmpty) break;
                }
              }
            }
          }
        } catch (_) {}
      }

      if (code.isEmpty) {
        // 若没有二级规则，直接将当前条目作为直链嗅探播放
        _popFrame();
        _handlePlayMedia(effectiveTargetUrl, item.title);
        return;
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        final currentItems = _pageStack.last.items;
        final finalItems = currentItems.isNotEmpty ? currentItems : resultItems;
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: finalItems,
            pageParams: engine.pageParams,
            isLoading: false,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 原地刷新子页面栈帧 (不新增栈深度)
  Future<void> _refreshSubpageFrame(PageFrame frame) async {
    if (_currentRule == null) return;
    final path = frame.subpagePath;
    if (path == null) return;

    setState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerIsolateRunner(rule: _currentRule!);
    engine.onPageTitleChanged = (newTitle) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(pageTitle: newTitle);
        });
      }
    };
    engine.onInitialResult = (initialItems) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final displayable = RuleItemFilter.filterDisplayItems(
          items: initialItems,
          isRootHome: false,
          hideRuleSearch: AppSettings.instance.hideRuleSearchInput,
          entry: 'subpage',
          path: frame.subpagePath,
        );
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: initialItems,
            isLoading: displayable.isEmpty,
          );
          if (displayable.isNotEmpty) {
            _isLoading = false;
          }
        });
      }
    };
    engine.onRefresh = () {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        _refreshSubpageFrame(_pageStack.last);
      }
    };
    engine.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
        });
      }
    };
    engine.onBack = (refresh) {
      if (mounted && _pageStack.length > 1) {
        _popFrame();
        if (refresh) _refreshCurrentFrame();
      }
    };

    final pageParams = frame.pageParams ?? HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);

    try {
      await engine.initSandbox(
        currentUrl: frame.targetUrl,
        page: 1,
        input: frame.targetUrl,
        initialPageParams: pageParams,
      );

      String code = '';
      if (frame.inlineRule != null && frame.inlineRule!.trim().isNotEmpty) {
        code = HikerJsEngine.cleanJsCodePrefix(frame.inlineRule!);
      }

      if (code.isEmpty) {
        final subPageInfo = (await engine.getSubPage(path));
        code = subPageInfo?['rule']?.toString() ?? (await engine.getSubPageRule(path)) ?? '';
      }
      if (code.isEmpty && _currentRule!.pages != null) {
        try {
          final pagesList = jsonDecode(_currentRule!.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map && (p['path'] == path || p['name'] == path)) {
                code = p['rule']?.toString() ?? '';
                break;
              }
            }
          }
        } catch (_) {}
      }

      if (code.isEmpty) {
        throw Exception('子页面 [$path] 未配置执行脚本');
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final currentItems = _pageStack.last.items;
        final finalItems = currentItems.isNotEmpty ? currentItems : resultItems;
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: finalItems,
            pageParams: engine.pageParams,
            isLoading: false,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 原地刷新影视详情选集栈帧
  Future<void> _refreshDetailFrame(PageFrame frame) async {
    if (_currentRule == null) return;

    setState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerIsolateRunner(rule: _currentRule!);
    engine.onPageTitleChanged = (newTitle) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(pageTitle: newTitle);
        });
      }
    };
    engine.onInitialResult = (initialItems) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final displayable = RuleItemFilter.filterDisplayItems(
          items: initialItems,
          isRootHome: false,
          hideRuleSearch: AppSettings.instance.hideRuleSearchInput,
          entry: 'detail',
        );
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: initialItems,
            isLoading: displayable.isEmpty,
          );
          if (displayable.isNotEmpty) {
            _isLoading = false;
          }
        });
      }
    };
    engine.onRefresh = () {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        _refreshDetailFrame(_pageStack.last);
      }
    };
    engine.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
        });
      }
    };
    engine.onBack = (refresh) {
      if (mounted && _pageStack.length > 1) {
        _popFrame();
        if (refresh) _refreshCurrentFrame();
      }
    };

    final pageParams = frame.pageParams ?? HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);

    try {
      await engine.initSandbox(
        currentUrl: frame.targetUrl,
        page: 1,
        input: frame.targetUrl,
        initialPageParams: pageParams,
      );

      String code = '';
      if (frame.inlineRule != null && frame.inlineRule!.trim().isNotEmpty) {
        code = HikerJsEngine.cleanJsCodePrefix(frame.inlineRule!);
      }

      if (code.isEmpty && frame.targetUrl.startsWith('hiker://page/')) {
        final path = frame.targetUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
        code = (await engine.getSubPageRule(path)) ?? '';
      }
      if (code.isEmpty) {
        code = _currentRule!.detailFindRule ?? '';
      }
      if (code.isEmpty) {
        code = (await engine.getSubPageRule('erji')) ?? (await engine.getSubPageRule('二级')) ?? (await engine.getSubPageRule('detail')) ?? '';
      }
      if (code.isEmpty && _currentRule!.pages != null) {
        try {
          final pagesList = jsonDecode(_currentRule!.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map) {
                final pName = p['name']?.toString() ?? '';
                final pPath = p['path']?.toString() ?? '';
                if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
                  code = p['rule']?.toString() ?? '';
                  if (code.isNotEmpty) break;
                }
              }
            }
          }
        } catch (_) {}
      }

      if (code.isEmpty) {
        _popFrame();
        _handlePlayMedia(frame.targetUrl, frame.pageTitle);
        return;
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final currentItems = _pageStack.last.items;
        final finalItems = currentItems.isNotEmpty ? currentItems : resultItems;
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: finalItems,
            pageParams: engine.pageParams,
            isLoading: false,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 智能刷新当前视口栈帧 (多级子页面感知)
  void _refreshCurrentFrame() {
    if (!mounted) return;
    if (_pageStack.length > 1) {
      final top = _pageStack.last;
      if (top.entry == 'subpage' && top.subpagePath != null) {
        _refreshSubpageFrame(top);
        return;
      } else if (top.entry == 'detail') {
        _refreshDetailFrame(top);
        return;
      } else if (top.entry == 'search' && (top.searchKeyword ?? '').isNotEmpty) {
        _refreshSearchFrame(top);
        return;
      }
    }
    _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
  }

  /// 原地刷新规则内搜索结果栈帧
  Future<void> _refreshSearchFrame(PageFrame frame) async {
    if (_currentRule == null) return;
    final kw = frame.searchKeyword ?? '';
    if (kw.isEmpty) return;

    setState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerIsolateRunner(rule: _currentRule!);
    try {
      String searchUrl = (_currentRule!.searchUrl ?? '').trim();
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent(kw));
      }
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = _currentRule!.url;
      }
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        input: kw,
        keyword: kw,
        myType: 'search',
      );

      String searchFind = (_currentRule!.searchFind ?? '').trim();
      if (searchFind.isEmpty) {
        if (searchUrl.startsWith('hiker://page/')) {
          final subPath = searchUrl
              .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
              .split('?')[0]
              .split('#')[0]
              .trim();
          searchFind = (await engine.getSubPageRule(subPath)) ?? '';
        }
        if (searchFind.isEmpty && (_currentRule!.findRule ?? '').trim().isNotEmpty) {
          searchFind = _currentRule!.findRule!.trim();
        }
      }

      final resultItems = searchFind.isNotEmpty ? await engine.executeCode(searchFind) : <RuleItem>[];
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
            pageParams: engine.pageParams,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 方案 1：透明感知 WAF 盾与验证码，自动唤起过盾半屏浮层并在验证通过后自愈刷新
  void _checkAndAutoPromptCaptcha(HikerRule targetRule, List<RuleItem> items, String? detectedCaptchaUrl) {
    if (_isCaptchaPrompting || !mounted) return;

    String? captchaTargetUrl = detectedCaptchaUrl;
    if (captchaTargetUrl == null || captchaTargetUrl.isEmpty) {
      final shieldItem = items.firstWhere(
        (it) => it.extra['isCaptchaShield'] == true ||
            it.extra['captchaUrl'] != null ||
            (RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false).hasMatch(it.title) &&
             it.url != null && it.url!.startsWith('http')),
        orElse: () => RuleItem.empty(),
      );
      if (shieldItem.title.isNotEmpty) {
        captchaTargetUrl = shieldItem.extra['captchaUrl']?.toString() ?? shieldItem.url;
      }
    }

    if (captchaTargetUrl == null || captchaTargetUrl.isEmpty) return;

    final uri = Uri.tryParse(captchaTargetUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;

    // 防抖守卫：同一主机 15 秒内最多唤起一次，避免并发打扰
    if (host.isNotEmpty && host == _lastPromptedCaptchaHost && (now - _lastPromptedCaptchaTime < 15000)) {
      return;
    }

    _lastPromptedCaptchaHost = host;
    _lastPromptedCaptchaTime = now;
    _isCaptchaPrompting = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _isCaptchaPrompting = false;
        return;
      }

      try {
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: captchaTargetUrl!,
          title: '源站安全人机验证',
          ruleTitle: targetRule.title,
          ua: targetRule.ua,
          onVerified: () {
            if (mounted) {
              debugPrint('[HomePage][${targetRule.title}] 验证通过，自动透明刷新当前视口');
              _refreshCurrentFrame();
            }
          },
        );
      } finally {
        _isCaptchaPrompting = false;
      }
    });
  }

  /// 转发至规则内搜索
  Future<void> _forwardToSearch(String keyword) async {
    final kw = keyword.trim();
    if (_currentRule == null) return;
    if (kw.isEmpty) {
      setState(() => _currentNavIndex = 1);
      return;
    }

    final hasRuleSearch = (_currentRule!.searchFind ?? '').trim().isNotEmpty ||
        (_currentRule!.searchUrl ?? '').trim().isNotEmpty;
    if (!hasRuleSearch) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SearchPage(rule: _currentRule, initialKeyword: kw),
        ),
      );
      return;
    }

    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
        scrollOffset: _scrollController.offset,
      );
    }

    final searchFrame = PageFrame(
      sessionId: 'search_${DateTime.now().millisecondsSinceEpoch}',
      rule: _currentRule!,
      entry: 'search',
      targetUrl: _currentRule!.searchUrl ?? '',
      pageTitle: '搜索: $kw',
      searchKeyword: kw,
      items: const [],
      isLoading: true,
    );

    setState(() {
      _pageStack.add(searchFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerIsolateRunner(rule: _currentRule!);
    try {
      String searchUrl = (_currentRule!.searchUrl ?? '').trim();
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent(kw));
      }
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = _currentRule!.url;
      }
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        input: kw,
        keyword: kw,
        myType: 'search',
      );

      String searchFind = (_currentRule!.searchFind ?? '').trim();
      if (searchFind.isEmpty) {
        if (searchUrl.startsWith('hiker://page/')) {
          final subPath = searchUrl
              .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
              .split('?')[0]
              .split('#')[0]
              .trim();
          searchFind = (await engine.getSubPageRule(subPath)) ?? '';
        }
        if (searchFind.isEmpty && (_currentRule!.findRule ?? '').trim().isNotEmpty) {
          searchFind = _currentRule!.findRule!.trim();
        }
      }

      final resultItems = searchFind.isNotEmpty ? await engine.executeCode(searchFind) : <RuleItem>[];
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == searchFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
            pageParams: engine.pageParams,
            isLoading: false,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == searchFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 弹出当前视口栈顶，退回上一层视口，并恢复滚动位置
  void _popFrame() {
    if (_pageStack.length <= 1) return;
    setState(() {
      _pageStack.removeLast();
      _isLoading = _pageStack.last.isLoading;
      _errorMessage = _pageStack.last.errorMessage;
    });

    // 自动恢复先前的滚动位置
    if (_pageStack.isNotEmpty) {
      final prevScroll = _pageStack.last.scrollOffset;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients && prevScroll > 0) {
          _scrollController.jumpTo(prevScroll);
        }
      });
    }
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
        label: '搜索',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library,
        label: '收藏',
      ),
      const AdaptiveNavigationItem(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings,
        label: '设置',
      ),
    ];

    final canPopStack = _pageStack.length > 1;
    final currentFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final isImmersiveSubpage = canPopStack && (
      (currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
      (currentFrame?.subpagePath ?? '').toLowerCase().contains('player') ||
      (currentFrame?.items.length == 1 && currentFrame!.items.first.colType == ArticleColType.x5WebviewSingle)
    );
    final isPureHome = _currentNavIndex == 0 && !canPopStack;
    final currentHomeItems = _pageStack.isNotEmpty ? _pageStack.last.items : const <RuleItem>[];
    final hasPureHomeImmersiveHero = isPureHome &&
        !_isLoading &&
        currentHomeItems.isNotEmpty &&
        ImmersiveHeroExtraction.extract(
          currentHomeItems,
          filterOptions: _currentRuleFilterOptions,
          selectedFilterValue: _selectedFilterValue,
        ).hasImmersiveHero;

    Widget bodyWidget;
    switch (_currentNavIndex) {
      case 1:
        bodyWidget = SearchPage(rule: _currentRule);
        break;
      case 2:
        bodyWidget = const FavoritesHistoryPage();
        break;
      case 3:
        bodyWidget = const SyncPage();
        break;
      case 0:
      default:
        bodyWidget = _buildResponsiveViewport(allowTopBleed: hasPureHomeImmersiveHero || isImmersiveSubpage);
        break;
    }

    // 非纯主页时各页面与二级栈的标题
    String? currentTitle;
    if (_currentNavIndex == 0 && canPopStack && _pageStack.isNotEmpty) {
      currentTitle = _pageStack.last.parentItem?.title ??
          (_pageStack.last.pageTitle.isNotEmpty ? _pageStack.last.pageTitle : _currentRule?.title);
    } else if (_currentNavIndex == 1) {
      currentTitle = '全网搜索';
    } else if (_currentNavIndex == 2) {
      currentTitle = '我的收藏与足迹';
    } else if (_currentNavIndex == 3) {
      currentTitle = '多端协同与设置';
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final double panelWidth = (isExpanded || isTv) ? 292.0 : math.min(screenWidth * 0.80, 310.0);

    return AnimatedBuilder(
      animation: _minusOneController,
      builder: (context, child) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_isMinusOneOpen) {
              _closeMinusOnePanel();
              return;
            }
            if (_currentNavIndex != 0) {
              setState(() => _currentNavIndex = 0);
              return;
            }
            if (canPopStack) {
              _popFrame();
              return;
            }
            final now = DateTime.now();
            if (_lastPopTime == null || now.difference(_lastPopTime!) > const Duration(seconds: 2)) {
              _lastPopTime = now;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('再按一次返回键退出墨海云笈'),
                  duration: Duration(seconds: 2),
                  behavior: SnackBarBehavior.floating,
                ),
              );
              return;
            }
            SystemNavigator.pop();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              child!,
              HomeMinusOneDrawer(
                animation: _minusOneController,
                controller: _minusOneController,
                panelWidth: panelWidth,
                rules: _rules,
                currentRule: _currentRule,
                onSelectRule: (rule) {
                  _closeMinusOnePanel();
                  _switchRule(rule);
                },
                onRefreshRules: _refreshRulesList,
                onOpenImport: () {
                  _closeMinusOnePanel();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RulesManagerPage(
                        onRuleSelected: (rule) {
                          Navigator.of(context).pop();
                          _switchRule(rule);
                        },
                      ),
                    ),
                  );
                },
                onOpenDownloads: () {
                  _closeMinusOnePanel();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DownloadsPage()),
                  );
                },
                onClose: _closeMinusOnePanel,
              ),
            ],
          ),
        );
      },
      child: AdaptiveScaffold(
        currentIndex: _currentNavIndex,
        showTitleBar: isPureHome && !isImmersiveSubpage,
        showSearch: isPureHome && !isImmersiveSubpage,
        showMenuButton: isPureHome && !isImmersiveSubpage,
        showNavigationBar: !isImmersiveSubpage,
        useTopBarNavigation: true,
        extendBodyBehindTitleBar: hasPureHomeImmersiveHero || isImmersiveSubpage,
        isScrolledOverHero: _scrolledPastHero,
        title: (isPureHome || isImmersiveSubpage) ? null : currentTitle,
        onBackTap: (_currentNavIndex == 0 && canPopStack) ? _popFrame : null,
        onNavigationChanged: (idx) {
          setState(() => _currentNavIndex = idx);
          if (idx == 0) {
            _refreshRulesList();
          } else {
            _closeMinusOnePanel();
          }
        },
        onBrandTap: () {
          if (_currentNavIndex != 0) {
            setState(() => _currentNavIndex = 0);
            _openMinusOnePanel();
          } else {
            _toggleMinusOnePanel();
          }
        },
        onMenuTap: () {
          if (_currentNavIndex != 0) {
            setState(() => _currentNavIndex = 0);
            _openMinusOnePanel();
          } else {
            _toggleMinusOnePanel();
          }
        },
        onSearchTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SearchPage(rule: _currentRule),
            ),
          );
        },
        searchPlaceholder: _currentRule != null
            ? '在「${_currentRule!.title}」或全网搜索...'
            : '搜索小程序、影片、全网资源...',
        brandTooltip: '负一屏 · 小程序列表',
        destinations: destinations,
        body: bodyWidget,
      ),
    );
  }

  /// 响应式主视口：主门户全幅直出 + 局部浮层滑动负一屏（右滑或点击左上角品牌图标滑出）
  Widget _buildResponsiveViewport({bool allowTopBleed = false}) {
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    final canPopStack = _pageStack.length > 1;
    final screenWidth = MediaQuery.of(context).size.width;
    final double panelWidth = (isExpanded || isTv) ? 292.0 : math.min(screenWidth * 0.80, 310.0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (canPopStack || isTv)
          ? null
          : (details) {
              _minusOneController.value =
                  (_minusOneController.value + details.delta.dx / panelWidth).clamp(0.0, 1.0);
            },
      onHorizontalDragEnd: (canPopStack || isTv)
          ? null
          : (details) {
              final vx = details.velocity.pixelsPerSecond.dx;
              if (vx > 320 || (vx.abs() <= 320 && _minusOneController.value >= 0.35)) {
                _openMinusOnePanel();
              } else {
                _closeMinusOnePanel();
              }
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            top: !allowTopBleed,
            left: !allowTopBleed,
            right: !allowTopBleed,
            bottom: false,
            child: _buildHomePortal(),
          ),
          if (CloudHandoffService.instance.activePointer != null)
            Positioned(
              right: 16,
              bottom: 58,
              child: _HandoffBannerWidget(
                key: ValueKey(
                  '${CloudHandoffService.instance.activePointer!.videoUrl}_${CloudHandoffService.instance.activePointer!.updatedAt}',
                ),
                pointer: CloudHandoffService.instance.activePointer!,
                onDismiss: () {
                  CloudHandoffService.instance.dismissPointer();
                },
                onPlay: () {
                  final pointer = CloudHandoffService.instance.activePointer;
                  if (pointer == null) return;
                  CloudHandoffService.instance.dismissPointer();
                  Navigator.of(context).pushNamed(
                    '/player',
                    arguments: {
                      'videoUrl': pointer.videoUrl,
                      'title': '${pointer.seriesTitle} - ${pointer.episodeTitle}',
                      'ruleTitle': pointer.ruleTitle,
                      'detailUrl': pointer.detailUrl,
                      'initialPosition': pointer.positionSeconds > 3 ? Duration(seconds: pointer.positionSeconds) : null,
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  /// 栈帧沉浸式页内返回导航栏 (全端统一替代顶栏面包屑与冗余操作区)
  Widget _buildStackNavHeader({PageFrame? currentFrame, required ThemeData theme, required bool isDark}) {
    // 方案 A 统一顶栏互斥守卫：TV 端或 PC 桌面端已由统一通顶顶栏 DeepCloudTitleBar 接管返回与标题，
    // 此时绝对隐匿页内重复标题栏，100% 消除双层返回栏重叠与视觉挤压！
    final isTv = DeviceProfile.isTv(context);
    final isDesktop = DeviceProfile.isDesktop(context);
    if (isTv || isDesktop) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          TvFocusable(
            onTap: _popFrame,
            borderRadius: BorderRadius.circular(20),
            scaleMultiplier: 1.08,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: isDark
                    ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.55)
                    : theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: theme.colorScheme.outlineVariant.withOpacity(0.35),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.arrow_back_ios_new_rounded,
                    size: 15,
                    color: theme.colorScheme.onSurface,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '返回',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_pageStack.length > 2) ...[
            const SizedBox(width: 8),
            TvFocusable(
              onTap: () {
                setState(() {
                  while (_pageStack.length > 1) {
                    _pageStack.removeLast();
                  }
                  _isLoading = _pageStack.isNotEmpty ? _pageStack.last.isLoading : false;
                  _errorMessage = _pageStack.isNotEmpty ? _pageStack.last.errorMessage : null;
                });
              },
              borderRadius: BorderRadius.circular(20),
              scaleMultiplier: 1.08,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withOpacity(0.35),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.home_outlined,
                      size: 16,
                      color: theme.colorScheme.onSurface,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '主页',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (currentFrame?.pageTitle != null && currentFrame!.pageTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                currentFrame.pageTitle,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHomePortal() {
    if (_isLoading && _pageStack.isEmpty) {
      return _buildLoadingState();
    }

    if (_errorMessage != null && _pageStack.isEmpty) {
      return _buildErrorState();
    }

    final currentFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final currentItems = currentFrame?.items ?? const [];

    final canPopStack = _pageStack.length > 1;
    final isRootHome = !canPopStack && (currentFrame == null || currentFrame.entry == 'home');
    final hideRuleSearch = AppSettings.instance.hideRuleSearchInput;

    final isImmersiveSubpage = canPopStack && (
      (currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
      (currentFrame?.subpagePath ?? '').toLowerCase().contains('player') ||
      (currentItems.length == 1 && currentItems.first.colType == ArticleColType.x5WebviewSingle)
    );

    final displayItems = RuleItemFilter.filterDisplayItems(
      items: currentItems,
      isRootHome: isRootHome,
      hideRuleSearch: hideRuleSearch,
      entry: currentFrame?.entry,
      path: currentFrame?.subpagePath,
    );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final frameLoading = currentFrame?.isLoading ?? false;
    final frameError = currentFrame?.errorMessage;
    final effectiveLoading = _isLoading || frameLoading;

    // 核心守卫 1: 当条目为空且处于加载中，全程维持 SpinKit 加载动画，绝不闪现空占位！
    if (displayItems.isEmpty && effectiveLoading) {
      if (canPopStack && !isImmersiveSubpage) {
        return Column(
          children: [
            _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),
            Expanded(
              child: _buildLoadingState(
                message: switch (currentFrame?.entry) {
                  'detail' || 'sdetail' => '正在加载详情内容与选集...',
                  'subpage' => '正在载入子页面...',
                  'search' => '正在检索匹配内容...',
                  _ => '正在装配视界数据...',
                },
              ),
            ),
          ],
        );
      }
      return _buildLoadingState();
    }

    // 核心守卫 2: 当条目为空且存在明确错误时，展示错误重试卡片
    if (displayItems.isEmpty && frameError != null) {
      if (canPopStack && !isImmersiveSubpage) {
        return Column(
          children: [
            _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),
            Expanded(child: _buildErrorState(errorMessage: frameError, isSubpage: true)),
          ],
        );
      }
      return _buildErrorState(errorMessage: frameError, isSubpage: false);
    }

    // 核心守卫 3: 只有当加载完全就绪且确认无任何数据时，才进入空状态占位
    if (displayItems.isEmpty && !effectiveLoading) {
      if (canPopStack && !isImmersiveSubpage) {
        return Column(
          children: [
            _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),
            Expanded(child: _buildEmptyPortalState(isSubpage: true)),
          ],
        );
      }
      return _buildEmptyPortalState(isSubpage: false);
    }

    // 网页型应用生态沉浸秒开
    final isSingleWebview = displayItems.length == 1 && displayItems.first.colType == ArticleColType.x5WebviewSingle;
    final hasContentItems = displayItems.any((it) =>
        it.colType != ArticleColType.x5WebviewSingle &&
        it.colType != ArticleColType.scrollButton &&
        it.colType != ArticleColType.flexButton &&
        it.colType != ArticleColType.input &&
        it.colType != ArticleColType.blankBlock);
    final isFloatWebview = !hasContentItems && displayItems.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        (it.desc!.contains('float') ||
            it.desc!.contains('100%') ||
            it.desc!.contains('screen') ||
            it.desc!.contains('flex') ||
            it.desc!.contains('full')));
    final webItem = isSingleWebview
        ? displayItems.first
        : displayItems.cast<RuleItem?>().firstWhere((it) => it?.colType == ArticleColType.x5WebviewSingle, orElse: () => null);
    final webUrl = (webItem?.url ?? '').trim();
    final hasWebSource = webUrl.isNotEmpty ||
        (webItem?.extra['html'] != null && webItem!.extra['html'].toString().trim().isNotEmpty) ||
        (webItem?.extra['js'] != null && webItem!.extra['js'].toString().trim().isNotEmpty);
    final isImmersivePage = isSingleWebview || isFloatWebview || isImmersiveSubpage;
    if (isImmersivePage && webItem != null && hasWebSource) {
      return HikerEmbeddedWebview(
        url: webUrl,
        ruleTitle: _currentRule?.title ?? webItem.title,
        extra: webItem.extra,
        onMediaDetected: (streamUrl) {
          _handlePlayMedia(streamUrl, _currentRule?.title ?? webItem.title);
        },
        onBack: () {
          if (_pageStack.length > 1) {
            _popFrame();
          } else {
            Navigator.of(context).maybePop();
          }
        },
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final filterDimensions = _currentRuleFilterDimensions;
    final filterOptions = _currentRuleFilterOptions;
    final isHomeEntry = currentFrame?.entry == 'home';

    final hasCustomButtons = displayItems.any((it) => it.colType == ArticleColType.scrollButton);

    final heroExtraction = ImmersiveHeroExtraction.extract(
      displayItems,
      filterOptions: (isHomeEntry && !hasCustomButtons && filterDimensions.length <= 1)
          ? filterOptions
          : const [],
      selectedFilterValue: _selectedFilterValue,
      enabled: isRootHome && _buildShieldBanner(context, displayItems) == null,
    );
    final useImmersiveHero = heroExtraction.hasImmersiveHero && heroExtraction.heroItem != null;
    final gridItems = useImmersiveHero ? heroExtraction.remainingItems : displayItems;

    final isCompactScreen = DeviceProfile.isCompact(context);
    final double statusBarTop = MediaQuery.of(context).viewPadding.top;
    final double titleBarSafeTop = (isCompactScreen && !isTv ? statusBarTop : 0) +
        (isTv ? 56.0 : (isCompactScreen ? 48.0 : 42.0));

    return Column(
      children: [
        // 沉浸式页内返回按钮（全端统一替代顶栏面包屑与冗余操作区，沉浸式子页面自闭环绝不插入挤压）
        if (canPopStack && !isImmersiveSubpage)
          _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),

        // 安全风控过盾与人机验证智能横幅
        if (_buildShieldBanner(context, displayItems) != null)
          _buildShieldBanner(context, displayItems)!,

        // 智能互斥：只有当前规则声明了分类且规则自身未生成 scroll_button 控件（且未被巨幕悬浮导航接管）时才渲染外层分类栏
        if (isHomeEntry && !hasCustomButtons && filterDimensions.length > 1)
          DynamicFilterBar(
            key: ValueKey('multi_filter_${_currentRule?.id}'),
            dimensions: filterDimensions,
            initialValues: _selectedFilterMap,
            onFilterChanged: _onMultiFilterChanged,
          )
        else if (isHomeEntry && !hasCustomButtons && filterOptions.isNotEmpty && !(useImmersiveHero && heroExtraction.usedExternalFilters))
          FilterBar(
            options: filterOptions,
            selectedValue: _selectedFilterValue,
            onSelected: _onFilterSelected,
          ),

        Expanded(
          child: (effectiveLoading && displayItems.isEmpty)
              ? _buildLoadingState(
                  message: switch (currentFrame?.entry) {
                    'detail' || 'sdetail' => '正在加载详情内容与选集...',
                    'subpage' => '正在载入子页面...',
                    'search' => '正在检索匹配内容...',
                    _ => '正在装配视界数据...',
                  },
                )
              : Stack(
                  children: [
                    RefreshIndicator(
                      onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true),
                      child: SingleChildScrollView(
                        key: const PageStorageKey('home_scroll_view'),
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: useImmersiveHero
                            ? EdgeInsets.zero
                            : EdgeInsets.symmetric(
                                horizontal: isTv ? 24 : (isExpanded ? 20 : 10),
                                vertical: 6,
                              ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (useImmersiveHero)
                              HikerBannerCarousel(
                                item: heroExtraction.heroItem!,
                                customSlides: heroExtraction.heroSlides,
                                immersiveMode: true,
                                topSafePadding: titleBarSafeTop,
                                overlayNavItems: heroExtraction.overlayNavItems,
                                onOverlayNavTap: (nav) {
                                  if (nav.ruleItem != null) {
                                    _handleItemTap(nav.ruleItem!);
                                  } else if (nav.filterOption != null) {
                                    _onFilterSelected(nav.filterOption!);
                                  }
                                },
                                onItemClick: _handleItemTap,
                                onPlayMedia: (streamUrl) => _handlePlayMedia(streamUrl, ''),
                              ),
                            Padding(
                              padding: useImmersiveHero
                                  ? EdgeInsets.symmetric(
                                      horizontal: isTv ? 24 : (isExpanded ? 20 : 10),
                                      vertical: 8,
                                    )
                                  : EdgeInsets.zero,
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: isTv ? 1680 : (isExpanded ? 1180 : double.infinity),
                                  ),
                                  child: LayoutBuilder(
                                    builder: (ctx, constraints) {
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          StaggeredGrid.count(
                                            crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                                            mainAxisSpacing: isTv ? 16 : 8,
                                            crossAxisSpacing: isTv ? 16 : 8,
                                            children: ColTypeResolver.buildFlowTiles(
                                              context: context,
                                              items: gridItems,
                                              availableWidth: constraints.maxWidth,
                                              onItemTap: _handleItemTap,
                                              onPlayMedia: (streamUrl) => _handlePlayMedia(streamUrl, ''),
                                              onLongPress: _showItemContextMenu,
                                            ),
                                          ),
                                          if (_isLoadingMore)
                                            Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 18),
                                              child: Center(
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Text(
                                                      '正在加载更多...',
                                                      style: TextStyle(
                                                        fontSize: 12.5,
                                                        color: theme.hintColor,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_isRefreshing)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SizedBox(
                          height: 2.5,
                          child: LinearProgressIndicator(
                            backgroundColor: Colors.transparent,
                            valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  void _handlePlayMedia(String streamUrl, String title) {
    HikerMediaRouter.openDetected(
      context,
      streamUrl,
      title: title,
      rule: _currentRule,
      detailUrl: _pageStack.lastOrNull?.targetUrl,
    );
  }

  void _handleItemTap(RuleItem item) {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl == 'toast://请认真阅读以上内容' || item.title.contains('秒后继续') || item.title.contains('我同意以上要求')) {
      final ruleVersion = _currentRule!.version;
      AppDatabase.instance.putVar('${_currentRule!.title}@first', ruleVersion);
      AppDatabase.instance.clearRuleCache('${_currentRule!.id}_${_selectedFilterValue}');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已确认使用条款，正在进入主页...'),
          duration: Duration(seconds: 1),
        ),
      );
      _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
      return;
    }

    // 智能提交联动：在二级子页面/动态页面 (如验证码输入页) 中，当用户按回车或点输入框右侧确认/提交按钮时，
    // 若输入框自身 URL 为空或 hiker://empty，则自动寻找当前页面中下一个具备有效操作的条目 (如 "验证（看不清点图片刷新）") 一键触发展开认证
    if (item.colType == ArticleColType.input && (rawUrl == 'hiker://empty' || rawUrl.isEmpty)) {
      final currentFrameItems = _pageStack.isNotEmpty ? _pageStack.last.items : const <RuleItem>[];
      final nextActionItem = currentFrameItems.cast<RuleItem?>().firstWhere(
        (it) {
          if (it == null || it == item) return false;
          final u = (it.url ?? '').trim();
          if (u.isEmpty || u == 'hiker://empty') return false;
          if (it.colType == ArticleColType.pic1Full || it.colType == ArticleColType.pic1Center) return false;
          return u.contains('@lazyRule=') || u.contains('@rule=') || u.contains('toast://') || u.startsWith('http');
        },
        orElse: () => null,
      );
      if (nextActionItem != null) {
        _handleItemTap(nextActionItem);
        return;
      }
    }

    final currentTargetUrl = _pageStack.isNotEmpty ? _pageStack.last.targetUrl : _currentRule?.url;
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: _currentRule!,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: _refreshCurrentFrame,
      onUpdateItems: (items) {
        if (mounted && _pageStack.isNotEmpty) {
          setState(() {
            _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: items);
          });
        }
      },
      onReplaceSingleItem: (oldItem, newItem) {
        if (mounted && _pageStack.isNotEmpty) {
          final currentItems = List<RuleItem>.from(_pageStack.last.items);
          final idx = currentItems.indexWhere(
            (it) => identical(it, oldItem) || (it.title == oldItem.title && it.url == oldItem.url),
          );
          if (idx != -1) {
            currentItems[idx] = newItem;
            setState(() {
              _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: currentItems);
            });
          }
        }
      },
      onUiAction: (action) {
        if (mounted && _pageStack.isNotEmpty) {
          final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
          setState(() {
            _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
          });
        }
      },
      // 核心对齐：子页面与二级详情直接在当前主视口原地转发！
      onForwardSubpage: (it, path, targetUrl, {inlineRule}) => _forwardToSubpage(it, path, targetUrl, inlineRule: inlineRule),
      onForwardDetail: (it, targetUrl, {inlineRule}) => _forwardToDetail(it, targetUrl, inlineRule: inlineRule),
      onSwitchRule: (ruleTitle, category) async {
        final target = await AppDatabase.instance.getRuleByTitle(ruleTitle);
        if (target != null && mounted) {
          _switchRule(target);
          if (category != null && category.isNotEmpty) {
            _executeCurrentRule(filter: category);
          }
        }
      },
      onPlayVideo: (url, title) {
        if (!context.mounted) return;
        final topFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
        final isDetailFrame = topFrame?.entry == 'detail';
        final seriesTitle = isDetailFrame ? (topFrame?.pageTitle ?? '') : '';
        final cleanEp = HikerRichText.getPlainText(title).trim();
        final displayTitle = (seriesTitle.isNotEmpty && cleanEp.isNotEmpty && !cleanEp.contains(seriesTitle))
            ? '$seriesTitle - $cleanEp'
            : (cleanEp.isNotEmpty ? cleanEp : (seriesTitle.isNotEmpty ? seriesTitle : '正在播放'));
        final playlist = topFrame != null
            ? EpisodeCluster.buildPlayerPlaylist(topFrame.items, item)
            : (episodes: const <Map<String, String>>[], initialIndex: 0);
        debugPrint('[HomePage] onPlayVideo 启动播放器: url=$url, title=$displayTitle');
        Navigator.of(context).pushNamed(
          '/player',
          arguments: {
            'videoUrl': url,
            'title': displayTitle,
            'ruleTitle': _currentRule?.title,
            'detailUrl': isDetailFrame ? topFrame!.targetUrl : item.url,
            if (playlist.episodes.isNotEmpty) 'episodes': playlist.episodes,
            if (playlist.episodes.isNotEmpty) 'initialEpisodeIndex': playlist.initialIndex,
          },
        );
      },
      currentUrl: currentTargetUrl,
      currentHtml: _jsEngine?.preloadedHtml,
      currentItems: _pageStack.isNotEmpty ? _pageStack.last.items : null,
    );
  }

  void _openCaptchaModal() {
    if (_currentRule == null) return;
    String targetUrl = _currentRule!.url.trim();
    if (targetUrl.startsWith('js:') || targetUrl.isEmpty) {
      final reg = RegExp(r'https?://[^\s/$.?#].[^\s]*');
      final match = reg.firstMatch(_currentRule!.sourceJson ?? '') ??
          reg.firstMatch(_currentRule!.classUrl ?? '') ??
          reg.firstMatch(_currentRule!.findRule ?? '');
      if (match != null) {
        targetUrl = match.group(0)!;
      }
    }
    if (!targetUrl.startsWith('http')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前规则未配置有效 HTTP 地址，无需过盾')),
      );
      return;
    }
    HikerBrowserService.instance.openCaptchaModal(
      context,
      url: targetUrl,
      ruleTitle: _currentRule!.title,
      ua: _currentRule!.ua,
      onVerified: () {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('过盾成功，已更新 Cookie 并刷新页面')),
        );
        _executeCurrentRule();
      },
    );
  }

  Widget _buildEmptyPortalState({bool isSubpage = false}) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    theme.colorScheme.primary.withOpacity(0.15),
                    theme.colorScheme.secondary.withOpacity(0.1),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Center(
                child: Icon(
                  isSubpage ? Icons.movie_filter_outlined : Icons.explore_outlined,
                  size: 42,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isSubpage ? '暂无选集 · 未获取到数据' : '视界辽阔 · 暂无数据',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.2,
                color: theme.textTheme.titleMedium?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isSubpage
                  ? '当前条目未解析出有效内容或选集\n您可以尝试重新加载、检查规则，或查看诊断日志'
                  : '当前小程序未返回分类或条目\n您可以切换规则、从市场安装优质规则，或一键从电脑端同步',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: isSubpage
                  ? [
                      FilledButton.icon(
                        onPressed: _refreshCurrentFrame,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重新加载'),
                      ),
                      TextButton.icon(
                        onPressed: () => RuleExecutionDiagnostics.showSheet(context, ruleTitle: _currentRule?.title),
                        icon: const Icon(Icons.bug_report_outlined, size: 18),
                        label: const Text('诊断日志'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _popFrame,
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('返回上一级'),
                      ),
                    ]
                  : [
                      FilledButton.icon(
                        onPressed: () => _executeCurrentRule(forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重新加载'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const MarketPage()),
                          );
                        },
                        icon: const Icon(Icons.storefront_rounded, size: 18),
                        label: const Text('规则市场'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _showRulePickerSheet,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: const Text('切换规则'),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          setState(() => _currentNavIndex = 3);
                        },
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: const Text('设置'),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState({String? message}) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SpinKitFadingCircle(
            color: theme.colorScheme.primary,
            size: 42,
          ),
          const SizedBox(height: 16),
          Text(
            message ?? '正在装配视界数据...',
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState({String? errorMessage, bool isSubpage = false}) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.wifi_off_rounded, size: 36, color: Colors.amber),
            ),
            const SizedBox(height: 16),
            const Text(
              '视界数据获取异常',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              errorMessage ?? _errorMessage ?? '网络连接超时或规则沙箱求值失败',
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: isSubpage
                  ? [
                      FilledButton.icon(
                        onPressed: _refreshCurrentFrame,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重试'),
                      ),
                      TextButton.icon(
                        onPressed: () => RuleExecutionDiagnostics.showSheet(context, ruleTitle: _currentRule?.title),
                        icon: const Icon(Icons.bug_report_outlined, size: 18),
                        label: const Text('诊断日志'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _popFrame,
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('返回上一级'),
                      ),
                    ]
                  : [
                      FilledButton.icon(
                        onPressed: () => _executeCurrentRule(forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重试'),
                      ),
                      OutlinedButton(
                        onPressed: _showRulePickerSheet,
                        child: const Text('切换规则'),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  void _showRulePickerSheet() async {
    await _refreshRulesList();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final mediaQuery = MediaQuery.of(ctx);
        return Container(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: theme.dividerColor.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Row(
                  children: [
                    const Icon(Icons.layers_rounded, size: 20),
                    const SizedBox(width: 8),
                    const Text(
                      '切换视界小程序',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('规则管理'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => RulesManagerPage(
                              onRuleSelected: (rule) {
                                Navigator.of(context).pop();
                                _switchRule(rule);
                              },
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: mediaQuery.size.height * 0.45,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _rules.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final r = _rules[idx];
                      final isSelected = r.id == _currentRule?.id;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _switchRule(r);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? theme.colorScheme.primary.withOpacity(0.08)
                                : theme.cardColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? theme.colorScheme.primary
                                  : theme.dividerColor.withOpacity(0.1),
                              width: isSelected ? 1.5 : 0.8,
                            ),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: isSelected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.surfaceVariant,
                                child: Icon(
                                  Icons.extension_rounded,
                                  size: 18,
                                  color: isSelected ? Colors.white : Colors.grey,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r.title,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                        color: isSelected ? theme.colorScheme.primary : null,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${r.author.isNotEmpty ? r.author : "默认"} · v${r.version}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: theme.hintColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: theme.colorScheme.primary,
                                  size: 20,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 安全风控过盾与人机验证智能横幅
  Widget? _buildShieldBanner(BuildContext context, List<RuleItem> items) {
    if (items.isEmpty) return null;
    if (_currentRule?.type == 'tool' || _currentRule?.group == '元模板' || _currentRule?.title.contains('模板') == true) {
      return null;
    }
    final hasMediaCards = items.any((it) =>
        it.colType.name.startsWith('movie') ||
        it.colType.name.startsWith('card') ||
        it.colType.name.startsWith('pic'));
    if (hasMediaCards) return null;

    final shieldRegex = RegExp(r'(?:Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)', caseSensitive: false);
    final matchIdx = items.indexWhere((it) {
      // 排除普通工具设置开关（如“过验证（自动过人机验证）已开启”）
      if (it.title.contains('已开启') || it.title.contains('已关闭') || it.title.contains('开关')) return false;
      return shieldRegex.hasMatch(it.title);
    });
    if (matchIdx < 0) return null;
    final shieldItem = items[matchIdx];

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(isDark ? 0.15 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.withOpacity(0.35)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.security_rounded, color: Colors.amber, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  shieldItem.title.replaceAll(RegExp(r'^[❌⚠️🔄\s]+'), ''),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '目标站点可能开启了安全身份防爬验证，请点击右侧按钮验证',
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.verified_user_rounded, size: 14),
            label: const Text('过盾验证', style: TextStyle(fontSize: 11.5)),
            onPressed: () {
              if (_currentRule != null) {
                // 优先取条目中携带的实际验证地址，其次取引擎嗅探到的验证地址，最后回退至规则提取的 HTTP 地址
                String targetUrl = shieldItem.extra['captchaUrl']?.toString() ??
                    _jsEngine?.detectedCaptchaUrl ??
                    '';
                if (targetUrl.isEmpty) {
                  if (_currentRule!.url.startsWith('http')) {
                    targetUrl = _currentRule!.url;
                  } else {
                    final reg = RegExp(r'https?://[^\s/$.?#].[^\s]*');
                    final match = reg.firstMatch(_currentRule!.sourceJson ?? '') ??
                        reg.firstMatch(_currentRule!.classUrl ?? '') ??
                        reg.firstMatch(_currentRule!.findRule ?? '');
                    if (match != null) targetUrl = match.group(0)!;
                  }
                }
                HikerBrowserService.instance.openCaptchaModal(
                  context,
                  url: targetUrl,
                  ruleTitle: _currentRule!.title,
                  ua: _currentRule!.ua,
                  onVerified: () => _executeCurrentRule(forceRefresh: true),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

/// 跨设备播放接力活动浮窗 (支持5秒无操作自动消失、进出平滑动效与触摸保持保护)
class _HandoffBannerWidget extends StatefulWidget {
  final HandoffPointer pointer;
  final VoidCallback onDismiss;
  final VoidCallback onPlay;

  const _HandoffBannerWidget({
    Key? key,
    required this.pointer,
    required this.onDismiss,
    required this.onPlay,
  }) : super(key: key);

  @override
  State<_HandoffBannerWidget> createState() => _HandoffBannerWidgetState();
}

class _HandoffBannerWidgetState extends State<_HandoffBannerWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  Timer? _autoDismissTimer;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.12),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _controller.forward();
    _startTimer();
  }

  void _startTimer() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(const Duration(seconds: 5), () {
      _triggerDismiss();
    });
  }

  void _pauseTimer() {
    _autoDismissTimer?.cancel();
  }

  void _resumeTimer() {
    if (!_isDismissing) {
      _startTimer();
    }
  }

  Future<void> _triggerDismiss() async {
    if (_isDismissing || !mounted) return;
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    try {
      await _controller.reverse();
    } catch (_) {}
    if (mounted) {
      widget.onDismiss();
    }
  }

  @override
  void didUpdateWidget(covariant _HandoffBannerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pointer.updatedAt != widget.pointer.updatedAt ||
        oldWidget.pointer.videoUrl != widget.pointer.videoUrl) {
      _isDismissing = false;
      _controller.forward();
      _startTimer();
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pointer = widget.pointer;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenW = MediaQuery.of(context).size.width;
    final cardWidth = math.min(340.0, math.max(260.0, screenW - 32));

    return MouseRegion(
      onEnter: (_) => _pauseTimer(),
      onExit: (_) => _resumeTimer(),
      child: Listener(
        onPointerDown: (_) => _pauseTimer(),
        onPointerUp: (_) => _resumeTimer(),
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SlideTransition(
            position: _slideAnimation,
            child: Material(
              elevation: 10,
              shadowColor: Colors.black.withOpacity(0.22),
              borderRadius: BorderRadius.circular(16),
              color: isDark ? theme.colorScheme.surfaceContainerHigh : theme.colorScheme.surface,
              child: Container(
                width: cardWidth,
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: theme.colorScheme.primary.withOpacity(0.28),
                    width: 0.9,
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      theme.colorScheme.primary.withOpacity(isDark ? 0.14 : 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.phonelink_ring_rounded,
                          color: theme.colorScheme.primary,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '跨端接力 · 来自${pointer.deviceName}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          pointer.progressFormatted,
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.textTheme.bodySmall?.color?.withOpacity(0.75),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            _triggerDismiss();
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: theme.hintColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${pointer.seriesTitle} ${pointer.episodeTitle}'.trim(),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 15),
                          label: const Text('接力续播', style: TextStyle(fontSize: 12)),
                          onPressed: () {
                            _triggerDismiss();
                            widget.onPlay();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
