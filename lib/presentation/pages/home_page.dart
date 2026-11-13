import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/page_frame.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/router/hiker_action.dart';
import '../components/col_type_resolver.dart';
import '../components/adaptive_scaffold.dart';
import '../components/filter_bar.dart';
import '../components/hiker_accordion_sidebar.dart';
import '../components/hiker_rich_text.dart';
import 'rules_manager_page.dart';
import 'search_page.dart';
import 'sync_page.dart';
import 'favorites_history_page.dart';
import 'downloads_page.dart';
import 'market_page.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/market/rule_import_service.dart';
import '../components/hiker_embedded_webview.dart';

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

class _HomePageState extends State<HomePage> {
  int _currentNavIndex = 0;
  List<HikerRule> _rules = [];
  HikerRule? _currentRule;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingMore = false;
  int _currentPage = 1;
  String? _errorMessage;
  String _selectedFilterValue = '';
  Map<String, String> _selectedFilterMap = {};

  // 主视口页面栈体系 (In-Viewport Forwarding)
  final List<PageFrame> _pageStack = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _homeSearchController = TextEditingController();

  HikerJsEngine? _jsEngine;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadRulesAndInit();
    CloudHandoffService.instance.addListener(_onHandoffUpdate);
    CloudHandoffService.instance.checkLatestHandoff();
    RuleImportService.changeNotifier.addListener(_onRuleListChanged);
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200 &&
        !_isLoadingMore &&
        !_isLoading &&
        _currentRule != null) {
      _loadMore();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    RuleImportService.changeNotifier.removeListener(_onRuleListChanged);
    CloudHandoffService.instance.removeListener(_onHandoffUpdate);
    _scrollController.dispose();
    _homeSearchController.dispose();
    _jsEngine?.dispose();
    super.dispose();
  }

  void _onHandoffUpdate() {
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
        } else if (_currentRule == null || !_rules.any((r) => r.id == _currentRule!.id)) {
          if (_rules.isNotEmpty) {
            _currentRule = _rules.first;
            _initCategorySelection();
            _executeCurrentRule();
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
      final rules = await AppDatabase.instance.getAllRules();

      // 旗舰级出厂预置规则《模板汇盒》
      final defaultRule = HikerRule(
        id: '1',
        title: '模板汇盒',
        author: '官方精选',
        version: '3.0.0',
        url: 'hiker://empty##模板汇盒',
        className: '热播精选&院线大片&国产热剧&欧美经典&动漫新番',
        classUrl: 'hot&movie&tv&us&anime',
        findRule: '''js:
var cate = MY_CATE || 'hot';
var page = MY_PAGE || 1;
var d = [];

if (page === 1) {
  d.push({
    title: '🌟 DeepCloud 移动视界 · 全天候超清流媒体中心',
    desc: '跨平台端云协同 · 支持 4K 蓝光与自适应码率切换',
    pic: 'https://images.unsplash.com/photo-1536440136628-849c177e76a1?w=1200&auto=format&fit=crop',
    url: 'toast://欢迎使用 DeepCloud 移动视界',
    col_type: 'pic_1_card'
  });
}

var list = [];
if (cate === 'anime') {
  list = [
    { title: '咒术回战 第二季', desc: '9.4分 · 涩谷事变篇全集', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '葬送的芙莉莲', desc: '9.6分 · 旅途与记忆的诗篇', pic: 'https://images.unsplash.com/photo-1607604276583-eef5d076aa5f?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '间谍过家家 剧场版', desc: '8.8分 · 代号白代号行动', pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '鬼灭之刃 柱训练篇', desc: '9.2分 · 极速迎战无限城', pic: 'https://images.unsplash.com/photo-1563089145-599997674d42?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '铃芽之旅 (4K HDR)', desc: '9.0分 · 新海诚灾难三部曲', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '进击的巨人 最终季', desc: '9.8分 · 完结篇后篇巨献', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
} else if (cate === 'movie') {
  list = [
    { title: '流浪地球 2 (4K杜比)', desc: '9.3分 · 50岁以上出列', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '奥本海默 (IMAX 60fps)', desc: '9.1分 · 诺兰执导普罗米修斯', pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '沙丘 2 (杜比全景声)', desc: '9.0分 · 厄拉科斯星之战', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '周处除三害 (无删减版)', desc: '8.7分 · 阮经天硬派反黑', pic: 'https://images.unsplash.com/photo-1489599849927-2ee91cede3ba?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '星际穿越 (4K重映)', desc: '9.6分 · 爱能跨越维度与光年', pic: 'https://images.unsplash.com/photo-1506703719100-a0f3a48c0f86?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '头号玩家 (HDR高帧)', desc: '8.9分 · 虚拟绿洲冒险', pic: 'https://images.unsplash.com/photo-1538481199705-c710c4e965fc?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
} else if (cate === 'tv') {
  list = [
    { title: '繁花 (双语双轨)', desc: '9.2分 · 王家卫执导 黄河路风云', pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '庆余年 第二季', desc: '8.8分 · 范闲京都朝堂博弈', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '三体 电视剧版', desc: '8.9分 · 倒计时与古筝行动', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '狂飙 (全39集)', desc: '9.1分 · 安欣与高启强双线交锋', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '漫长的季节 (12集全)', desc: '9.4分 · 辛爽导演悬疑神作', pic: 'https://images.unsplash.com/photo-1489599849927-2ee91cede3ba?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '隐秘的角落 (4K重制)', desc: '9.0分 · 一起去爬山吗', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
} else if (cate === 'us') {
  list = [
    { title: '权力的游戏 (4K重制版)', desc: '9.3分 · 凛冬将至维斯特洛大陆', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '绝命毒师 (全五季)', desc: '9.6分 · 经典高分犯罪神剧', pic: 'https://images.unsplash.com/photo-1506703719100-a0f3a48c0f86?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '怪奇物语 第四季', desc: '9.2分 · 霍金斯小镇逆世界', pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '黑镜 (前三季经典)', desc: '9.4分 · 科技人性寓言故事', pic: 'https://images.unsplash.com/photo-1563089145-599997674d42?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
} else {
  list = [
    { title: '流浪地球 2 (4K杜比)', desc: '9.3分 · 50岁以上出列', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '繁花 (双语双轨)', desc: '9.2分 · 王家卫执导 黄河路风云', pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '咒术回战 第二季', desc: '9.4分 · 涩谷事变篇全集', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '奥本海默 (IMAX 60fps)', desc: '9.1分 · 诺兰执导普罗米修斯', pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '庆余年 第二季', desc: '8.8分 · 范闲京都朝堂博弈', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '葬送的芙莉莲', desc: '9.6分 · 旅途与记忆的诗篇', pic: 'https://images.unsplash.com/photo-1607604276583-eef5d076aa5f?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
}

for (var i = 0; i < list.length; i++) {
  d.push({
    title: list[i].title,
    desc: list[i].desc,
    pic: list[i].pic,
    url: list[i].url,
    col_type: 'movie_3'
  });
}
setResult(d);
''',
        pages: '[]',
      );

      if (rules.isEmpty) {
        try {
          await AppDatabase.instance.insertOrUpdateRule(defaultRule);
        } catch (e) {
          debugPrint('insertOrUpdateRule error: $e');
        }
        _rules = [defaultRule];
      } else {
        _rules = List<HikerRule>.from(rules);
      }

      if (_rules.isNotEmpty) {
        final activeId = await AppDatabase.instance.getActiveRuleId();
        if (activeId != null && _rules.any((r) => r.id == activeId)) {
          _currentRule = _rules.firstWhere((r) => r.id == activeId);
        } else {
          _currentRule = _rules.first;
        }
        _initCategorySelection();
        await _executeCurrentRule();
      }
    } catch (e, stack) {
      debugPrint('_loadRulesAndInit error: $e\n$stack');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// 动态提取多维度分类 (海阔 @@ 规范)
  List<FilterDimension> get _currentRuleFilterDimensions {
    if (_currentRule == null) return [];
    final rawNames = _currentRule!.className?.trim() ?? '';
    final rawUrls = _currentRule!.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];
    if (rawNames.contains('@@') || rawUrls.contains('@@')) {
      return FilterDimension.parseHikerDimensions(rawNames, rawUrls);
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
  Future<void> _executeCurrentRule({String? filter, bool forceRefresh = false}) async {
    if (_currentRule == null) return;

    final activeCate = filter ?? _selectedFilterValue;
    final cacheKey = '${_currentRule!.id}_$activeCate';

    // 1. SWR 零秒首帧直出
    bool hasRenderedFromCache = false;
    if (!forceRefresh) {
      final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);
      if (cachedRecord != null && cachedRecord['items_json'] != null) {
        try {
          final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
          final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
          final hasTransient = cachedItems.any((it) => it.title.contains('秒后继续') || it.url == 'toast://请认真阅读以上内容');
          if (hasTransient) {
            await AppDatabase.instance.clearRuleCache(cacheKey);
          } else if (cachedItems.isNotEmpty && mounted) {
            setState(() {
              _setOrUpdateHomeFrame(cachedItems, activeCate);
              _isLoading = false;
              _errorMessage = null;
            });
            hasRenderedFromCache = true;
          }
        } catch (_) {}
      }
    }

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

    _jsEngine?.dispose();
    _jsEngine = HikerJsEngine(rule: _currentRule!);

    // 挂载动态 UI 操作与页面刷新回调
    _jsEngine!.onInitialResult = (initialItems) {
      if (mounted) {
        setState(() {
          _setOrUpdateHomeFrame(initialItems, activeCate);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    _jsEngine!.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty) {
        final currentItems = _pageStack.last.items;
        final updatedItems = HikerUiActions.applyActions(currentItems, [action]);
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updatedItems);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    _jsEngine!.onRefresh = () {
      if (mounted) {
        _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
      }
    };

    // 2. 异步沙箱执行
    try {
      String targetUrl = _currentRule!.url;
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
          _setOrUpdateHomeFrame(items, activeCate);
          _isLoading = false;
          _isRefreshing = false;
        });
      }

      // 仅当条目为稳定内容时存入 L1 缓存表供下次 0ms 瞬间直出
      final currentSnapshot = _pageStack.isNotEmpty ? _pageStack.first.items : items;
      final isTransientNotice = currentSnapshot.any((it) => it.title.contains('秒后继续') || it.url == 'toast://请认真阅读以上内容');
      if (!isTransientNotice) {
        final itemsJson = jsonEncode(currentSnapshot.map((e) => e.toJson()).toList());
        await AppDatabase.instance.saveRuleCache(
          cacheKey,
          _currentRule!.title,
          itemsJson,
        );
      }
    } catch (e) {
      if (!hasRenderedFromCache && mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
          _isRefreshing = false;
        });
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
    );

    if (_pageStack.isEmpty) {
      _pageStack.add(homeFrame);
    } else {
      _pageStack[0] = homeFrame;
    }
  }

  /// 海阔规范分页加载更多 (滚动触底触发)
  Future<void> _loadMore() async {
    if (_isLoadingMore || _currentRule == null || _pageStack.isEmpty) return;

    final targetFrame = _pageStack.first;
    final nextPage = _currentPage + 1;
    setState(() => _isLoadingMore = true);

    try {
      final activeCate = _selectedFilterValue;
      String targetUrl = _currentRule!.url;
      if (activeCate.isNotEmpty && targetUrl.contains('fyclass')) {
        targetUrl = targetUrl.replaceAll('fyclass', activeCate);
      }
      targetUrl = targetUrl.replaceAll('fypage', nextPage.toString());

      final nextEngine = HikerJsEngine(rule: _currentRule!);
      await nextEngine.initSandbox(
        currentUrl: targetUrl,
        page: nextPage,
        input: targetUrl,
        myCate: activeCate,
      );

      final nextItems = await nextEngine.executeHome();
      nextEngine.dispose();

      if (mounted && nextItems.isNotEmpty) {
        setState(() {
          _currentPage = nextPage;
          final combined = List<RuleItem>.from(targetFrame.items)..addAll(nextItems);
          _pageStack[0] = targetFrame.copyWith(items: combined);
        });
      }
    } catch (e) {
      debugPrint('[HomePage] _loadMore error: $e');
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  /// 长按条目弹出海阔标准操作菜单 (复制链接/标题/收藏/浏览器打开)
  void _showItemContextMenu(RuleItem item) {
    final theme = Theme.of(context);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 4),
                child: HikerRichText(
                  text: item.title,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (item.url != null && item.url!.isNotEmpty) ...[
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('复制链接'),
                  subtitle: Text(item.url!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: item.url!));
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('链接已复制到剪贴板')));
                  },
                ),
              ],
              ListTile(
                leading: const Icon(Icons.title_rounded),
                title: const Text('复制标题'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: HikerRichText.getPlainText(item.title)));
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('标题已复制到剪贴板')));
                },
              ),
              if (item.url != null && (item.url!.startsWith('http://') || item.url!.startsWith('https://')))
                ListTile(
                  leading: const Icon(Icons.open_in_browser_rounded),
                  title: const Text('打开网页'),
                  onTap: () {
                    Navigator.pop(ctx);
                    HikerBrowserService.instance.openInAppBrowser(
                      context,
                      url: item.url!,
                      title: HikerRichText.getPlainText(item.title),
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.star_outline_rounded),
                title: const Text('收藏此条目'),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await AppDatabase.instance.addFavorite(
                      id: '${_currentRule?.id ?? '0'}_${item.url.hashCode}',
                      ruleTitle: _currentRule?.title ?? '海阔视界',
                      title: HikerRichText.getPlainText(item.title),
                      detailUrl: item.url ?? '',
                      picUrl: item.img,
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已加入收藏')));
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('收藏失败: $e')));
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onFilterSelected(FilterOption option) {
    if (_selectedFilterValue == option.value) return;
    setState(() {
      _selectedFilterValue = option.value;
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
    });
    _executeCurrentRule(filter: combined);
  }

  void _switchRule(HikerRule rule) {
    if (_currentRule?.id == rule.id && _pageStack.length <= 1) return;
    AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _currentRule = rule;
      _pageStack.clear(); // 切换规则清空历史视口栈
      _initCategorySelection();
    });

    _executeCurrentRule();
  }

  // =========================================================================
  // --- 主视口页面转发与栈帧流转控制器 (In-Viewport Forwarding) ---
  // =========================================================================

  /// 转发至子页面 (hiker://page/{path})
  Future<void> _forwardToSubpage(RuleItem item, String path, String targetUrl) async {
    if (_currentRule == null) return;

    // 记录上一栈帧的滚动位置
    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
        scrollOffset: _scrollController.offset,
      );
    }

    final pageTitle = item.title.isNotEmpty ? item.title : path;
    final subpageFrame = PageFrame(
      sessionId: 'subpage_${DateTime.now().millisecondsSinceEpoch}',
      rule: _currentRule!,
      entry: 'subpage',
      targetUrl: targetUrl,
      pageTitle: pageTitle,
      subpagePath: path,
      parentItem: item,
      items: const [],
    );

    setState(() {
      _pageStack.add(subpageFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    // 独立沙箱执行子页面规则
    final engine = HikerJsEngine(rule: _currentRule!);
    try {
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
      );

      final subPageInfo = engine.getSubPage(path);
      String code = subPageInfo?['rule']?.toString() ?? engine.getSubPageRule(path) ?? '';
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
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == subpageFrame.sessionId) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.dispose();
    }
  }

  /// 转发至影视二级详情选集页 (Detail In-Viewport)
  Future<void> _forwardToDetail(RuleItem item, String targetUrl) async {
    if (_currentRule == null) return;

    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
        scrollOffset: _scrollController.offset,
      );
    }

    final detailFrame = PageFrame(
      sessionId: 'detail_${DateTime.now().millisecondsSinceEpoch}',
      rule: _currentRule!,
      entry: 'detail',
      targetUrl: targetUrl,
      pageTitle: item.title,
      parentItem: item,
      items: const [],
    );

    setState(() {
      _pageStack.add(detailFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerJsEngine(rule: _currentRule!);
    try {
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
      );

      String code = '';
      if (targetUrl.startsWith('hiker://page/')) {
        final path = targetUrl.replaceFirst('hiker://page/', '').split('?')[0].split('##')[0].trim();
        code = engine.getSubPageRule(path) ?? '';
      }
      if (code.isEmpty) {
        code = _currentRule!.detailFindRule ?? '';
      }
      if (code.isEmpty) {
        code = engine.getSubPageRule('erji') ?? engine.getSubPageRule('二级') ?? engine.getSubPageRule('detail') ?? '';
      }

      if (code.isEmpty) {
        // 若没有二级规则，直接将当前条目作为直链嗅探播放
        _popFrame();
        _handlePlayMedia(targetUrl, item.title);
        return;
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == detailFrame.sessionId) {
        setState(() {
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
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerJsEngine(rule: _currentRule!);
    try {
      await engine.initSandbox(
        currentUrl: frame.targetUrl,
        page: 1,
        input: frame.targetUrl,
      );

      final subPageInfo = engine.getSubPage(path);
      String code = subPageInfo?['rule']?.toString() ?? engine.getSubPageRule(path) ?? '';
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
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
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

  /// 原地刷新影视详情选集栈帧
  Future<void> _refreshDetailFrame(PageFrame frame) async {
    if (_currentRule == null) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerJsEngine(rule: _currentRule!);
    try {
      await engine.initSandbox(
        currentUrl: frame.targetUrl,
        page: 1,
      );

      String code = '';
      if (frame.targetUrl.startsWith('hiker://page/')) {
        final path = frame.targetUrl.replaceFirst('hiker://page/', '').split('?')[0].split('##')[0].trim();
        code = engine.getSubPageRule(path) ?? '';
      }
      if (code.isEmpty) {
        code = _currentRule!.detailFindRule ?? '';
      }
      if (code.isEmpty) {
        code = engine.getSubPageRule('erji') ?? engine.getSubPageRule('二级') ?? engine.getSubPageRule('detail') ?? '';
      }

      if (code.isEmpty) {
        _popFrame();
        _handlePlayMedia(frame.targetUrl, frame.pageTitle);
        return;
      }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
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
      }
    }
    _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
  }

  /// 转发至规则内搜索
  Future<void> _forwardToSearch(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty || _currentRule == null) return;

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
    );

    setState(() {
      _pageStack.add(searchFrame);
      _isLoading = true;
      _errorMessage = null;
    });

    final engine = HikerJsEngine(rule: _currentRule!);
    try {
      String searchUrl = (_currentRule!.searchUrl ?? '').replaceAll('**', kw);
      if (!searchUrl.startsWith('http')) {
        searchUrl = _currentRule!.url;
      }
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        input: kw,
      );

      final searchFind = _currentRule!.searchFind ?? _currentRule!.findRule ?? '';
      final resultItems = await engine.executeCode(searchFind);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == searchFrame.sessionId) {
        setState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == searchFrame.sessionId) {
        setState(() {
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
      _isLoading = false;
      _errorMessage = null;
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
        bodyWidget = _buildResponsiveViewport();
        break;
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final canPopStack = _pageStack.length > 1;

    return PopScope(
      canPop: _currentNavIndex != 0 || !canPopStack,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (_currentNavIndex == 0 && canPopStack) {
          _popFrame();
        }
      },
      child: AdaptiveScaffold(
        currentIndex: _currentNavIndex,
        onNavigationChanged: (idx) {
          setState(() => _currentNavIndex = idx);
          if (idx == 0) {
            _refreshRulesList();
          }
        },
        destinations: destinations,
        appBar: _currentNavIndex == 0 ? _buildAppBar(context, canPopStack, isExpanded || isTv) : null,
        drawer: (_currentNavIndex == 0 && !isExpanded && !isTv)
            ? Drawer(
                child: SafeArea(
                  child: HikerAccordionSidebar(
                    rules: _rules,
                    currentRule: _currentRule,
                    onSelectRule: (rule) {
                      Navigator.of(context).pop();
                      _switchRule(rule);
                    },
                    onRefreshRules: _refreshRulesList,
                    onOpenImport: () {
                      Navigator.of(context).pop();
                      setState(() => _currentNavIndex = 3);
                    },
                    onOpenDownloads: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
                    },
                  ),
                ),
              )
            : null,
        body: bodyWidget,
      ),
    );
  }

  /// 顶栏面包屑与导航控制
  PreferredSizeWidget _buildAppBar(BuildContext context, bool canPopStack, bool isDesktopOrTv) {
    final currentFrame = _pageStack.isNotEmpty ? _pageStack.last : null;

    return AppBar(
      leading: canPopStack
          ? IconButton(
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
              tooltip: '返回上一级',
              onPressed: _popFrame,
            )
          : null,
      title: canPopStack
          ? Text(
              '${_currentRule?.title ?? ""} > ${currentFrame?.pageTitle ?? ""}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            )
          : InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: _showRulePickerSheet,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        _currentRule?.title ?? '海阔视界',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                  ],
                ),
              ),
            ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search_rounded),
          tooltip: '全网搜索',
          onPressed: () {
            setState(() => _currentNavIndex = 1);
          },
        ),
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          tooltip: '刷新',
          onPressed: _refreshCurrentFrame,
        ),
        IconButton(
          icon: const Icon(Icons.security_rounded),
          tooltip: '网页过盾验证',
          onPressed: _openCaptchaModal,
        ),
      ],
    );
  }

  /// 响应式主视口：全幅自适应展示，由左侧统一多端导航条驱动
  Widget _buildResponsiveViewport() {
    return _buildHomePortal();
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

    final displayItems = currentItems.where((it) {
      final hasTitle = it.title.trim().isNotEmpty && it.title.trim() != 'null';
      final hasDesc = it.desc != null && it.desc!.trim().isNotEmpty;
      final hasImg = it.img != null && it.img!.trim().isNotEmpty && !it.img!.startsWith('hiker://images/null');
      final isLayout = it.colType == ArticleColType.line ||
          it.colType == ArticleColType.lineBlank ||
          it.colType == ArticleColType.blankBlock;
      final isInput = it.colType == ArticleColType.input;
      final isWebview = it.colType == ArticleColType.x5WebviewSingle;

      // 排版分隔线、输入框、网页容器始终保留
      if (isLayout || isInput || isWebview) return true;
      // 卡片必须有可见标题、描述或有效图片，杜绝无字无图幽灵卡片
      return hasTitle || hasDesc || hasImg;
    }).toList();

    if (displayItems.isEmpty && !_isLoading) {
      return _buildEmptyPortalState();
    }

    // 网页型应用生态沉浸秒开
    final isSingleWebview = displayItems.length == 1 && displayItems.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = displayItems.any((it) => it.colType == ArticleColType.x5WebviewSingle && (it.desc?.contains('float') ?? false));
    if ((isSingleWebview || isFloatWebview) && (displayItems.first.url ?? '').trim().startsWith('http')) {
      final webItem = isSingleWebview ? displayItems.first : displayItems.firstWhere((it) => it.colType == ArticleColType.x5WebviewSingle);
      return HikerEmbeddedWebview(
        url: (webItem.url ?? '').trim(),
        ruleTitle: _currentRule?.title ?? webItem.title,
        extra: webItem.extra,
        onMediaDetected: (streamUrl) {
          _handlePlayMedia(streamUrl, _currentRule?.title ?? webItem.title);
        },
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final filterDimensions = _currentRuleFilterDimensions;
    final filterOptions = _currentRuleFilterOptions;
    final isHomeEntry = currentFrame?.entry == 'home';

    return Column(
      children: [
        // 跨端秒级播放接力横幅
        _buildHandoffBanner(context),

        // 安全风控过盾与人机验证智能横幅
        if (_buildShieldBanner(context, displayItems) != null)
          _buildShieldBanner(context, displayItems)!,

        // 100% 对齐 PC 端截图中部原生大搜索输入框 (搜索 + 放大镜按钮)
        if (isHomeEntry)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            height: 42,
            decoration: BoxDecoration(
              color: isDark
                  ? Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.35)
                  : Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.55),
              borderRadius: BorderRadius.circular(21),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
              ),
            ),
            padding: const EdgeInsets.only(left: 16, right: 3),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _homeSearchController,
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: '搜索',
                      hintStyle: TextStyle(fontSize: 13, color: Theme.of(context).hintColor),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    onSubmitted: _forwardToSearch,
                  ),
                ),
                GestureDetector(
                  onTap: () => _forwardToSearch(_homeSearchController.text),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF1E293B),
                    ),
                    child: Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: isDark ? Colors.black87 : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),

        // 只有当前规则明确声明了 class_name / class_url 分类时才动态渲染分类栏
        if (isHomeEntry && filterDimensions.length > 1)
          DynamicFilterBar(
            dimensions: filterDimensions,
            initialValues: _selectedFilterMap,
            onFilterChanged: _onMultiFilterChanged,
          )
        else if (isHomeEntry && filterOptions.isNotEmpty)
          FilterBar(
            options: filterOptions,
            selectedValue: _selectedFilterValue,
            onSelected: _onFilterSelected,
          ),

        Expanded(
          child: (_isLoading && displayItems.isEmpty)
              ? _buildLoadingState()
              : Stack(
                  children: [
                    RefreshIndicator(
                      onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true),
                      child: SingleChildScrollView(
                        key: const PageStorageKey('home_scroll_view'),
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.symmetric(
                          horizontal: isTv ? 24 : (isExpanded ? 20 : 10),
                          vertical: 6,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isTv ? 1400 : (isExpanded ? 1100 : double.infinity),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StaggeredGrid.count(
                                  crossAxisCount: 60,
                                  mainAxisSpacing: isTv ? 16 : 8,
                                  crossAxisSpacing: isTv ? 16 : 8,
                                  children: ColTypeResolver.buildFlowTiles(
                                    context: context,
                                    items: displayItems,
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
                            ),
                          ),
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
    Navigator.of(context).pushNamed(
      '/player',
      arguments: {
        'videoUrl': streamUrl,
        'title': title,
        'ruleTitle': _currentRule?.title,
      },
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
      onUiAction: (action) {
        if (mounted && _pageStack.isNotEmpty) {
          final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
          setState(() {
            _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
          });
        }
      },
      // 核心对齐：子页面与二级详情直接在当前主视口原地转发！
      onForwardSubpage: (it, path, targetUrl) => _forwardToSubpage(it, path, targetUrl),
      onForwardDetail: (it, targetUrl) => _forwardToDetail(it, targetUrl),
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
        final topFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
        final isDetailFrame = topFrame?.entry == 'detail';
        final seriesTitle = isDetailFrame ? (topFrame?.pageTitle ?? '') : '';
        final cleanEp = HikerRichText.getPlainText(title).trim();
        final displayTitle = (seriesTitle.isNotEmpty && cleanEp.isNotEmpty && !cleanEp.contains(seriesTitle))
            ? '$seriesTitle - $cleanEp'
            : (cleanEp.isNotEmpty ? cleanEp : (seriesTitle.isNotEmpty ? seriesTitle : '正在播放'));
        Navigator.of(context).pushNamed(
          '/player',
          arguments: {
            'videoUrl': url,
            'title': displayTitle,
            'ruleTitle': _currentRule?.title,
            'detailUrl': isDetailFrame ? topFrame!.targetUrl : item.url,
          },
        );
      },
      currentUrl: currentTargetUrl,
      currentHtml: _jsEngine?.preloadedHtml,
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
      onVerified: () {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('过盾成功，已更新 Cookie 并刷新页面')),
        );
        _executeCurrentRule();
      },
    );
  }

  Widget _buildEmptyPortalState() {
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
                  Icons.explore_outlined,
                  size: 42,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              '视界辽阔 · 暂无数据',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.2,
                color: theme.textTheme.titleMedium?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '当前小程序未返回分类或条目\n您可以切换规则、从市场安装优质规则，或一键从电脑端同步',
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
              children: [
                FilledButton.icon(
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
                    setState(() => _currentNavIndex = 4);
                  },
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('多端同步'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState() {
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
            '正在装配视界数据...',
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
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
              _errorMessage ?? '网络连接超时或规则沙箱求值失败',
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
              children: [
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
                        setState(() => _currentNavIndex = 3);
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

  Widget _buildHandoffBanner(BuildContext context) {
    final pointer = CloudHandoffService.instance.activePointer;
    if (pointer == null) return const SizedBox.shrink();

    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 6),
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

  /// 安全风控过盾与人机验证智能横幅
  Widget? _buildShieldBanner(BuildContext context, List<RuleItem> items) {
    if (items.isEmpty) return null;
    final hasMediaCards = items.any((it) =>
        it.colType.name.startsWith('movie') ||
        it.colType.name.startsWith('card') ||
        it.colType.name.startsWith('pic'));
    if (hasMediaCards) return null;

    final shieldRegex = RegExp(r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)', caseSensitive: false);
    final matchIdx = items.indexWhere((it) => shieldRegex.hasMatch(it.title));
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
                HikerBrowserService.instance.openCaptchaModal(
                  context,
                  url: _currentRule!.url.startsWith('http') ? _currentRule!.url : '',
                  ruleTitle: _currentRule!.title,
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
