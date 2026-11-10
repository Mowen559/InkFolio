import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_ui_actions.dart';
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
import '../../core/browser/hiker_browser_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/market/market_service.dart';
import '../../core/market/rule_import_service.dart';
import '../components/deep_adaptive_grid_view.dart';
import '../components/hiker_embedded_webview.dart';
import '../../domain/models/deepcloud_spec.dart';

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
    RuleImportService.changeNotifier.addListener(_onRuleListChanged);
  }

  @override
  void dispose() {
    RuleImportService.changeNotifier.removeListener(_onRuleListChanged);
    CloudHandoffService.instance.removeListener(_onHandoffUpdate);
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
    { title: '绝命毒师 (全5季)', desc: '9.7分 · 老白与小粉的制毒传奇', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '怪奇物语 第四季', desc: '9.2分 · 颠倒世界的魔王逆袭', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '黑袍纠察队 (第四季)', desc: '8.9分 · 祖国人与反英雄阵营', pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '风骚律师 (最终季)', desc: '9.8分 · 索尔·古德曼的落幕', pic: 'https://images.unsplash.com/photo-1489599849927-2ee91cede3ba?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '最后生还者 (第一季)', desc: '9.1分 · 乔尔与艾莉废土生存', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
  ];
} else {
  list = [
    { title: '流浪地球 2 (4K杜比)', desc: '9.3分 · 院线科幻巨献', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '繁花 (王家卫导演)', desc: '9.2分 · 沪语版全集', pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '沙丘 2 (杜比视界)', desc: '9.0分 · 史诗科幻大片', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '咒术回战 涉谷事变', desc: '9.4分 · 现象级热血动漫', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '庆余年 第二季', desc: '8.8分 · 范闲京都归来', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' },
    { title: '奥本海默 (IMAX 60fps)', desc: '9.1分 · 原子弹之父传记', pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' }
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
        detailFindRule: '''js:
var d = [];
d.push({
  title: MY_RULE.title || '影片详情',
  desc: '高清蓝光原画 · 全网多线路极速解析',
  col_type: 'movie_1_vertical_pic'
});
d.push({ title: '在线播放选集 (点击直接播放)', col_type: 'text_1' });
var sampleStreams = [
  {
    name: '第 1 集 (4K蓝光原盘)',
    url: MY_URL || 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    backups: JSON.stringify([
      { name: '备用线路1 (Google CDN)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4' },
      { name: '备用线路2 (开源微电影)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4' }
    ])
  },
  {
    name: '第 2 集 (1080P超清)',
    url: MY_URL || 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    backups: JSON.stringify([
      { name: '备用线路1 (Google CDN)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4' }
    ])
  },
  { name: '第 3 集 (高速备用流)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4' },
  { name: '第 4 集 (备用高清流)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4' }
];
for (var i = 0; i < sampleStreams.length; i++) {
  var it = {
    title: sampleStreams[i].name,
    url: sampleStreams[i].url,
    col_type: 'flex_button'
  };
  if (sampleStreams[i].backups) {
    it.backupSources = sampleStreams[i].backups;
  }
  d.push(it);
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
        // 全量自愈：升级所有旧版规则为最新高品质规则
        for (int i = 0; i < _rules.length; i++) {
          final r = _rules[i];
          if (r.id == '1' || r.title == '模板汇盒') {
            if (r.findRule == null || r.findRule!.contains("csdown") || r.className == null || r.className!.isEmpty) {
              try {
                await AppDatabase.instance.insertOrUpdateRule(defaultRule);
                _rules[i] = defaultRule;
              } catch (_) {}
            }
          } else {
            for (final preset in MarketService.defaultPresetRules) {
              if (r.id == preset.id || r.title == preset.title) {
                if (r.findRule == null || r.findRule!.contains("csdown") || r.className == null || r.className!.isEmpty) {
                  final upgraded = preset.toHikerRule();
                  try {
                    await AppDatabase.instance.insertOrUpdateRule(upgraded);
                    _rules[i] = upgraded;
                  } catch (_) {}
                }
                break;
              }
            }
          }
        }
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

  Future<void> _executeCurrentRule({String? filter, bool forceRefresh = false}) async {
    if (_currentRule == null) return;

    final activeCate = filter ?? _selectedFilterValue;
    final cacheKey = '${_currentRule!.id}_$activeCate';

    // 1. SWR 零秒首帧直出：优先尝试命中本地 L1 快照，瞬间消除空白等待 (forceRefresh 时强行穿透)
    bool hasRenderedFromCache = false;
    if (!forceRefresh) {
      final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);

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
    }

    if (!hasRenderedFromCache) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    _jsEngine?.dispose();
    _jsEngine = HikerJsEngine(rule: _currentRule!);

    // 挂载动态 UI 操作与页面刷新回调
    _jsEngine!.onUiAction = (action) {
      if (mounted) {
        setState(() {
          _items = HikerUiActions.applyActions(_items, [action]);
        });
      }
    };
    _jsEngine!.onRefresh = () {
      if (mounted) {
        _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
      }
    };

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
    AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _currentRule = rule;
      _initCategorySelection();
    });

    _executeCurrentRule();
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
        if (idx == 0) {
          _refreshRulesList();
        }
      },
      destinations: destinations,
      appBar: _currentNavIndex == 0
          ? AppBar(
              title: InkWell(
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
                  onPressed: _executeCurrentRule,
                ),
                IconButton(
                  icon: const Icon(Icons.security_rounded),
                  tooltip: '网页过盾验证',
                  onPressed: _openCaptchaModal,
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onSelected: (val) {
                    if (val == 'market') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MarketPage()),
                      );
                    } else if (val == 'downloads') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const DownloadsPage()),
                      );
                    } else if (val == 'device_mode') {
                      _showDeviceModeDialog();
                    } else if (val == 'captcha') {
                      _openCaptchaModal();
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'captcha',
                      child: Row(
                        children: [
                          Icon(Icons.security_rounded, size: 20),
                          SizedBox(width: 10),
                          Text('网页过盾'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'market',
                      child: Row(
                        children: [
                          Icon(Icons.storefront_outlined, size: 20),
                          SizedBox(width: 10),
                          Text('生态市场'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'downloads',
                      child: Row(
                        children: [
                          Icon(Icons.download_for_offline_outlined, size: 20),
                          SizedBox(width: 10),
                          Text('离线缓存'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'device_mode',
                      child: Row(
                        children: [
                          Icon(Icons.devices_rounded, size: 20),
                          SizedBox(width: 10),
                          Text('界面形态'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            )
          : null,
      drawer: _currentNavIndex == 0 ? _buildDrawer() : null,
      body: bodyWidget,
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
        return Container(
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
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
                    color: Theme.of(context).dividerColor.withOpacity(0.2),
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
                    maxHeight: MediaQuery.of(context).size.height * 0.45,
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
                                ? Theme.of(context).colorScheme.primary.withOpacity(0.08)
                                : Theme.of(context).cardColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).dividerColor.withOpacity(0.1),
                              width: isSelected ? 1.5 : 0.8,
                            ),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: isSelected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.surfaceVariant,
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
                                        color: isSelected
                                            ? Theme.of(context).colorScheme.primary
                                            : null,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${r.author.isNotEmpty ? r.author : "默认"} · v${r.version}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context).hintColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: Theme.of(context).colorScheme.primary,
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
            const SizedBox(height: 32),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceVariant.withOpacity(0.4),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: theme.dividerColor.withOpacity(0.08),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.lightbulb_outline_rounded,
                      size: 22, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '提示：点击底部「小程序」可导入海阔口令；点击右上角 🔍 可直接检索全网影片与小说。',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ),
                ],
              ),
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
      child: Padding(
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
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  onPressed: _executeCurrentRule,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重试'),
                ),
                const SizedBox(width: 12),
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

  Widget _buildHomePortal() {
    if (_isLoading) {
      return _buildLoadingState();
    }

    if (_errorMessage != null) {
      return _buildErrorState();
    }

    if (_items.isEmpty) {
      return _buildEmptyPortalState();
    }

    // 海阔视界小程序 / 网页型应用生态深度对齐：
    // 若页面返回单条 x5_webview_single 或声明 100%&&float，直接以沉浸式内嵌容器渲染，零点击秒开！
    final isSingleWebview = _items.length == 1 && _items.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = _items.any((it) => it.colType == ArticleColType.x5WebviewSingle && (it.desc?.contains('float') ?? false));
    if ((isSingleWebview || isFloatWebview) && (_items.first.url ?? '').trim().startsWith('http')) {
      final webItem = isSingleWebview ? _items.first : _items.firstWhere((it) => it.colType == ArticleColType.x5WebviewSingle);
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
            onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(
                horizontal: isTv ? 24 : (isExpanded ? 24 : 12),
                vertical: 8,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isTv ? 1400 : (isExpanded ? 1100 : double.infinity),
                  ),
                  child: StaggeredGrid.count(
                    crossAxisCount: 60,
                    mainAxisSpacing: isTv ? 16 : 10,
                    crossAxisSpacing: isTv ? 16 : 10,
                    children: _items.map((item) {
                      return StaggeredGridTile.fit(
                        crossAxisCellCount: item.colType.spanCount,
                        child: ColTypeResolver.buildItemWidget(
                          context: context,
                          item: item,
                          onTap: () => _handleItemTap(item),
                          onPlayMedia: (streamUrl) => _handlePlayMedia(streamUrl, item.title),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ),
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
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: _currentRule!,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true),
      onUpdateItems: (items) {
        if (mounted) {
          setState(() {
            _items = items;
          });
        }
      },
      onUiAction: (action) {
        if (mounted) {
          setState(() {
            _items = HikerUiActions.applyActions(_items, [action]);
          });
        }
      },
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
                    onTap: () {
                      Navigator.of(context).pop();
                      _switchRule(rule);
                    },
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
              leading: const Icon(Icons.devices_rounded),
              title: const Text('设备形态模拟'),
              subtitle: Text(
                _getFormFactorLabel(DeviceProfile.overrideMode),
                style: const TextStyle(fontSize: 12),
              ),
              onTap: () {
                Navigator.of(context).pop();
                _showDeviceModeDialog();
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

  String _getFormFactorLabel(FormFactorOverride mode) {
    switch (mode) {
      case FormFactorOverride.auto:
        return '自动探测 (跟随物理窗口)';
      case FormFactorOverride.phone:
        return '强制手机形态 (<600dp)';
      case FormFactorOverride.tablet:
        return '强制平板/折叠屏 (600~840dp)';
      case FormFactorOverride.tv:
        return '强制客厅 TV (≥840dp + D-Pad)';
    }
  }

  void _showDeviceModeDialog() {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择设备形态模拟'),
        children: FormFactorOverride.values.map((mode) {
          final isSelected = DeviceProfile.overrideMode == mode;
          return SimpleDialogOption(
            onPressed: () {
              setState(() {
                DeviceProfile.overrideMode = mode;
              });
              Navigator.of(ctx).pop();
            },
            child: Row(
              children: [
                Icon(
                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: isSelected ? Theme.of(context).colorScheme.primary : null,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Text(
                  _getFormFactorLabel(mode),
                  style: TextStyle(
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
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
