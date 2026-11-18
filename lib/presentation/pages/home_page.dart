import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../domain/models/page_frame.dart';
import '../../domain/models/rule.dart';
import '../components/adaptive_scaffold.dart';
import '../components/filter_bar.dart';
import 'downloads_page.dart';
import 'favorites_history_page.dart';
import 'home/home_captcha_handler.dart';
import 'home/home_frame_router.dart';
import 'home/home_handoff_banner.dart';
import 'home/home_media_handler.dart';
import 'home/home_minus_one_drawer.dart';
import 'home/home_portal_view.dart';
import 'home/home_rule_picker_sheet.dart';
import 'home/home_rule_state_manager.dart';
import 'market_page.dart';
import 'rules_manager_page.dart';
import 'search_page.dart';
import 'sync_page.dart';

/// 移动端核心门户主页
///
/// 聚焦于视口布局组装、负一屏抽屉与顶层生命周期调度，
/// 业务逻辑委托至 [HomeCaptchaHandler]、[HomeFrameRouter]、[HomeMediaHandler] 与 [HomeRuleStateManager]。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _currentNavIndex = 0;
  List<HikerRule> _rules = [];
  HikerRule? _currentRule;

  final List<PageFrame> _pageStack = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _homeSearchController = TextEditingController();
  late final AnimationController _minusOneController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  late final HomeCaptchaHandler _captchaHandler = HomeCaptchaHandler();
  late final HomeRuleStateManager _ruleStateManager = HomeRuleStateManager(
    contextProvider: () => context,
    currentRuleProvider: () => _currentRule,
    pageStack: _pageStack,
    setState: (fn) {
      if (mounted) setState(fn);
    },
    onCaptchaDetected: (rule, items, captchaUrl) {
      _captchaHandler.checkAndAutoPromptCaptcha(
        context: context,
        targetRule: rule,
        items: items,
        detectedCaptchaUrl: captchaUrl,
        isMounted: mounted,
        onVerifiedRefresh: _refreshCurrentFrame,
      );
    },
    onPlayMedia: (url, title) => _mediaHandler.handlePlayMedia(url, title),
  );

  late final HomeFrameRouter _frameRouter = HomeFrameRouter(
    contextProvider: () => context,
    currentRuleProvider: () => _currentRule,
    pageStack: _pageStack,
    scrollController: _scrollController,
    setState: (fn) {
      if (mounted) setState(fn);
    },
    onRefreshCurrentFrame: _refreshCurrentFrame,
    onPopFrame: _popFrame,
    onPlayMedia: (url, title) => _mediaHandler.handlePlayMedia(url, title),
    onNavigateTo: (idx) => setState(() => _currentNavIndex = idx),
  );

  late final HomeMediaHandler _mediaHandler = HomeMediaHandler(
    contextProvider: () => context,
    currentRuleProvider: () => _currentRule,
    pageStack: _pageStack,
    preloadedHtmlProvider: () => _ruleStateManager.jsEngine?.preloadedHtml,
    setState: (fn) {
      if (mounted) setState(fn);
    },
    onRefreshCurrentFrame: _refreshCurrentFrame,
    onPopFrame: _popFrame,
    onSwitchRule: _switchRule,
    onForwardSubpage: (it, path, targetUrl, {inlineRule}) =>
        _frameRouter.forwardToSubpage(it, path, targetUrl, inlineRule: inlineRule),
    onForwardDetail: (it, targetUrl, {inlineRule}) =>
        _frameRouter.forwardToDetail(it, targetUrl, inlineRule: inlineRule),
    onExecuteCurrentRule: (cat) => _ruleStateManager.executeCurrentRule(filter: cat),
  );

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
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _pageStack.length != 1 ||
        _ruleStateManager.isLoadingMore ||
        _ruleStateManager.isLoading ||
        _ruleStateManager.isExecutingRule ||
        _ruleStateManager.isAutoPaging ||
        _currentRule == null) {
      return;
    }

    final isNearBottom = _scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200;
    if (!isNearBottom) return;

    if (_ruleStateManager.hasMore && _ruleStateManager.currentRuleSupportsPaging) {
      _ruleStateManager.loadMore();
      return;
    }

    if (_pageStack.isNotEmpty) {
      final currentItems = _pageStack.first.items;
      final nextPageItem = _ruleStateManager.findNextPageItem(currentItems);
      if (nextPageItem != null) {
        _ruleStateManager.triggerAutoNextPage(nextPageItem);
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
    _ruleStateManager.dispose();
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
            _ruleStateManager.initCategorySelection();
            _ruleStateManager.executeCurrentRule();
          }
        } else if (_currentRule == null || !_rules.any((r) => r.id == _currentRule?.id)) {
          if (_rules.isNotEmpty) {
            _currentRule = _rules.first;
            _ruleStateManager.initCategorySelection();
            _ruleStateManager.executeCurrentRule();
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
    setState(() => _ruleStateManager.isLoading = true);
    try {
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
        _ruleStateManager.initCategorySelection();
        await _ruleStateManager.executeCurrentRule();
      } else {
        _currentRule = null;
        if (mounted) {
          setState(() {
            _pageStack.clear();
            _ruleStateManager.isLoading = false;
          });
        }
      }
    } catch (e, stack) {
      debugPrint('_loadRulesAndInit error: $e\n$stack');
      if (mounted) {
        setState(() => _ruleStateManager.isLoading = false);
      }
    } finally {
      if (mounted && _pageStack.isNotEmpty) {
        setState(() => _ruleStateManager.isLoading = false);
      }
    }
  }

  void _switchRule(HikerRule rule) {
    final isSameRule = _currentRule?.id == rule.id;
    final hasValidContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;

    if (isSameRule && _pageStack.length <= 1 && hasValidContent) return;
    if (isSameRule && _ruleStateManager.isExecutingRule) return;

    AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _currentRule = rule;
      _ruleStateManager.currentPage = 1;
      _homeSearchController.clear();
      if (!isSameRule) {
        _pageStack.clear();
      } else {
        while (_pageStack.length > 1) {
          _pageStack.removeLast();
        }
      }
      _ruleStateManager.initCategorySelection();
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    _ruleStateManager.executeCurrentRule(forceRefresh: false);
  }

  void _refreshCurrentFrame() {
    if (!mounted) return;
    if (_pageStack.length > 1) {
      final top = _pageStack.last;
      if (top.entry == 'subpage' && top.subpagePath != null) {
        _frameRouter.refreshSubpageFrame(top);
        return;
      } else if (top.entry == 'detail') {
        _frameRouter.refreshDetailFrame(top);
        return;
      }
    }
    _ruleStateManager.executeCurrentRule(
      filter: _ruleStateManager.selectedFilterValue,
      forceRefresh: true,
    );
  }

  void _popFrame() {
    if (_pageStack.length <= 1) return;
    setState(() {
      _pageStack.removeLast();
      _ruleStateManager.isLoading = false;
      _ruleStateManager.errorMessage = null;
    });

    if (_pageStack.isNotEmpty) {
      final prevScroll = _pageStack.last.scrollOffset;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients && prevScroll > 0) {
          _scrollController.jumpTo(prevScroll);
        }
      });
    }
  }

  void _onFilterSelected(FilterOption option) {
    if (_ruleStateManager.selectedFilterValue == option.value) return;
    setState(() {
      _ruleStateManager.selectedFilterValue = option.value;
    });
    _ruleStateManager.executeCurrentRule(filter: option.value);
  }

  void _onMultiFilterChanged(Map<String, String> values) {
    final dims = _ruleStateManager.currentRuleFilterDimensions;
    final combined = dims.map((d) => values[d.key] ?? '').join('*');
    if (_ruleStateManager.selectedFilterValue == combined) return;
    setState(() {
      _ruleStateManager.selectedFilterMap = Map.from(values);
      _ruleStateManager.selectedFilterValue = combined;
    });
    _ruleStateManager.executeCurrentRule(filter: combined);
  }

  void _showRulePickerSheet() async {
    await _refreshRulesList();
    if (!mounted) return;
    HomeRulePickerSheet.show(
      context,
      rules: _rules,
      currentRule: _currentRule,
      onSelectRule: _switchRule,
      onOpenRulesManager: () {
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
    );
  }

  @override
  Widget build(BuildContext context) {
    const destinations = [
      AdaptiveNavigationItem(
        icon: Icons.home_outlined,
        selectedIcon: Icons.home,
        label: '主页',
      ),
      AdaptiveNavigationItem(
        icon: Icons.search_outlined,
        selectedIcon: Icons.search,
        label: '搜索',
      ),
      AdaptiveNavigationItem(
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library,
        label: '收藏',
      ),
      AdaptiveNavigationItem(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings,
        label: '设置',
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
        bodyWidget = const SyncPage();
        break;
      case 0:
      default:
        bodyWidget = _buildResponsiveViewport();
        break;
    }

    final canPopStack = _pageStack.length > 1;
    final isPureHome = _currentNavIndex == 0 && !canPopStack;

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

    return AnimatedBuilder(
      animation: _minusOneController,
      builder: (context, child) {
        return PopScope(
          canPop: _currentNavIndex != 0 || (!canPopStack && !_isMinusOneOpen),
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_currentNavIndex == 0 && _isMinusOneOpen) {
              _closeMinusOnePanel();
            } else if (_currentNavIndex == 0 && canPopStack) {
              _popFrame();
            }
          },
          child: child!,
        );
      },
      child: AdaptiveScaffold(
        currentIndex: _currentNavIndex,
        showTitleBar: isPureHome,
        showSearch: isPureHome,
        showMenuButton: isPureHome,
        title: isPureHome ? null : currentTitle,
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

  Widget _buildResponsiveViewport() {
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
          SafeArea(bottom: false, child: _buildHomePortal()),
          if (CloudHandoffService.instance.activePointer != null)
            Positioned(
              right: 16,
              bottom: 58,
              child: HomeHandoffBanner(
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
          HomeMinusOneDrawer(
            animation: _minusOneController,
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
  }

  Widget _buildHomePortal() {
    return HomePortalView(
      isLoading: _ruleStateManager.isLoading,
      isRefreshing: _ruleStateManager.isRefreshing,
      isLoadingMore: _ruleStateManager.isLoadingMore,
      errorMessage: _ruleStateManager.errorMessage,
      pageStack: _pageStack,
      currentRule: _currentRule,
      scrollController: _scrollController,
      homeSearchController: _homeSearchController,
      filterDimensions: _ruleStateManager.currentRuleFilterDimensions,
      selectedFilterMap: _ruleStateManager.selectedFilterMap,
      filterOptions: _ruleStateManager.currentRuleFilterOptions,
      selectedFilterValue: _ruleStateManager.selectedFilterValue,
      detectedCaptchaUrl: _ruleStateManager.jsEngine?.detectedCaptchaUrl,
      onRefresh: () => _ruleStateManager.executeCurrentRule(
        filter: _ruleStateManager.selectedFilterValue,
        forceRefresh: true,
      ),
      onRetry: () => _ruleStateManager.executeCurrentRule(forceRefresh: true),
      onSwitchRule: _showRulePickerSheet,
      onPopFrame: _popFrame,
      onResetToHome: () {
        setState(() {
          while (_pageStack.length > 1) {
            _pageStack.removeLast();
          }
          _ruleStateManager.isLoading = false;
          _ruleStateManager.errorMessage = null;
        });
      },
      onOpenMinusOne: _openMinusOnePanel,
      onSearchSubmitted: _frameRouter.forwardToSearch,
      onSearchChanged: () => setState(() {}),
      onMultiFilterChanged: _onMultiFilterChanged,
      onFilterSelected: _onFilterSelected,
      onItemTap: _mediaHandler.handleItemTap,
      onPlayMedia: (streamUrl) => _mediaHandler.handlePlayMedia(streamUrl, ''),
      onItemLongPress: _mediaHandler.showItemContextMenu,
      onVerified: () => _ruleStateManager.executeCurrentRule(forceRefresh: true),
      onOpenMarket: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const MarketPage()),
        );
      },
      onOpenSettings: () {
        setState(() => _currentNavIndex = 3);
      },
    );
  }
}
