import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/agent/agent_fuzzy_matcher.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/cache/rule_page_cache_lifecycle.dart';
import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_hiker_interop_helper.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/engine/hiker_ui_action_batcher.dart';
import '../../core/engine/isolate/isolate_assets_and_storage.dart';
import '../../core/engine/js_engine.dart';
import '../../core/history/recent_rules_store.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/market/rule_merge_strategy.dart';
import '../../core/player/multi_line_tab_extractor.dart';
import '../../core/player/playback_memory_pressure_guard.dart';
import '../../core/player/player_launch_guard.dart';
import '../../core/router/action/comic_context_helper.dart';
import '../../core/router/action/page_title_resolver.dart';
import '../../core/router/hiker_action.dart';
import '../../core/router/hiker_media_router.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/util/hiker_url_resolver.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/page_frame.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule_item_filter.dart';
import '../components/adaptive_scaffold.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../kernel/home_slot_hosts.dart';
import '../components/tv_focus_memory.dart';
import '../components/tv_focus_navigation.dart';
import '../components/col_type_sliver_builder.dart';
import '../components/filter_bar.dart';
import '../components/hiker_banner_carousel.dart';
import '../components/hiker_embedded_webview.dart';
import '../components/hiker_image.dart';
import '../components/hiker_item_context_menu.dart';
import '../components/immersive_hero_layout.dart';
import '../components/player/immersive_back_button.dart';
import '../dsl/dsl_preview_page.dart';
import '../toolkits/capability_base_opener.dart';
import '../toolkits/source_management_page.dart';
import 'downloads_page.dart';
import 'detail/detail_auto_play_resolver.dart';
import 'favorites_history_page.dart';
import 'home/home_detail_aggregation_helper.dart';
import 'home/home_detail_resume_helper.dart';
import 'home/home_empty_onboarding_canvas.dart';
import 'home/home_feature_guide_helper.dart';
import 'home/home_handoff_banner.dart';
import 'home/home_inline_player_host.dart';
import 'home/home_minus_one_drawer.dart';
import 'home/home_rule_picker_sheet.dart';
import 'home/home_shield_banner.dart';
import 'home/home_state_views.dart';
import 'market_page.dart';
import 'player/inline_player_bridge.dart';
import 'rules_manager_page.dart';
import 'search_page.dart';
import 'sync_page.dart';
import 'sync/cloud_auth_subpage.dart';
part 'home/home_actions_part.dart';
part 'home/home_execution_part.dart';
part 'home/home_navigation_part.dart';
part 'home/home_portal_part.dart';
/// 海阔视界移动端核心主页
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}
class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _focusMemory = TvFocusMemoryController();
  int _ruleSelectionEpoch = 0;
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
  final List<PageFrame> _pageStack = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _homeSearchController = TextEditingController();
  late final AnimationController _minusOneController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  DateTime? _lastPopTime;
  HikerIsolateRunner? _jsEngine;
  InlinePlaybackRequest? _activeInlinePlayback;
  final InlinePlayerBridge _inlineBridge = InlinePlayerBridge();
  final Set<String> _autoPlayedFrameIds = <String>{};
  final Set<String> _tabProbingFrameIds = <String>{};
  final _detailResumeTracker = HomeDetailResumeTracker();
  Timer? _asyncFrameTabTimer;
  bool _isResolvingAutoPlay = false;
  bool get _hasActiveInlinePlayer => !DeviceProfile.isTv(context) && _currentNavIndex == 0 && _pageStack.length > 1 && _activeInlinePlayback != null && _activeInlinePlayback!.frameSessionId == _pageStack.last.sessionId;
  void _mutateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }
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
    FeatureGuideAnchorRegistry.instance.pendingGuideRequest.addListener(_onPendingGuideRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      RuleClipboardDetector.instance.startForegroundWatch(
        () => context,
        canPrompt: () => mounted && AppSettings.instance.hasAcceptedUserAgreement && !DeviceProfile.isTv(context),
      );
      if (mounted && AppSettings.instance.hasAcceptedUserAgreement) {
        unawaited(_runStartupGuideSequence());
      }
    });
    _registerHomeAgentHandle();
  }
  HomeGuideActions _guideActions() => HomeGuideActions(
        onReloadRules: _refreshRulesList, onSwitchRule: _switchRule, currentRule: () => _currentRule, hasRules: () => _rules.isNotEmpty,
        isSidebarVisible: () => _isMinusOneOpen, openSidebar: _openMinusOnePanel, closeSidebar: _closeMinusOnePanel,
        isSidebarOpen: () => _minusOneController.value >= 0.999 && _minusOneController.status != AnimationStatus.reverse,
        openSettings: () { _closeMinusOnePanel(); _mutateState(() => _currentNavIndex = 3); },
      );
  Future<void> _runStartupGuideSequence() => HomeFeatureGuideHelper.runColdStartSequence(context, _guideActions());
  void _onPendingGuideRequest() => HomeFeatureGuideHelper.handlePendingRequest(
        context, mounted: mounted, ensureHomeTab: () { if (_currentNavIndex != 0) setState(() => _currentNavIndex = 0); }, actionsBuilder: _guideActions,
      );

  void _registerHomeAgentHandle() {
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'home_root',
      route: '/',
      ruleTitle: _currentRule?.title,
      scrollControllerProvider: () => _scrollController,
      onBack: () async {
        if (_isMinusOneOpen) {
          _closeMinusOnePanel();
          return true;
        }
        if (_currentNavIndex != 0) {
          setState(() => _currentNavIndex = 0);
          return true;
        }
        if (_pageStack.length > 1) {
          if (_hasActiveInlinePlayer && _inlineBridge.handleBack()) return true;
          _popFrame();
          return true;
        }
        return false;
      },
      onSwitchRule: (ruleName) async {
        final ranked = AgentFuzzyMatcher.rankCandidates(
          items: _rules,
          query: ruleName,
          titleOf: (r) => r.title,
        );
        if (ranked.isEmpty) return false;
        if (_currentNavIndex != 0) setState(() => _currentNavIndex = 0);
        _switchRule(ranked.first.item);
        return true;
      },
      onResetToHome: () async {
        if (_currentNavIndex != 0) setState(() => _currentNavIndex = 0);
        while (_pageStack.length > 1) {
          _popFrame();
        }
        return true;
      },
    ));
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (AppSettings.instance.hasAcceptedUserAgreement && !DeviceProfile.isTv(context)) {
        RuleClipboardDetector.instance.resumeForegroundWatch(context);
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      RuleClipboardDetector.instance.pauseForegroundWatch();
      PaintingBinding.instance.imageCache.clearLiveImages();
      HikerImageFallbackFetcher.instance.clearMemory();
    }
  }
  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    PlaybackMemoryPressureGuard.trimAllPlaybackCaches(clearWarmPlayer: true, clearPreloader: true, clearImageCache: true);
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

    final isNearBottom = _scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200;
    if (!isNearBottom) return;

    if (_hasMore && _currentRuleSupportsPaging) {
      _loadMore();
      return;
    }

    if (_pageStack.isNotEmpty) {
      final nextPageItem = _findNextPageItem(_pageStack.first.items);
      if (nextPageItem != null) {
        _triggerAutoNextPage(nextPageItem);
      }
    }
  }

  @override
  void dispose() {
    RuleClipboardDetector.instance.stopForegroundWatch();
    AgentContextRegistry.instance.unregister('home_root');
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_onScroll);
    RuleImportService.changeNotifier.removeListener(_onRuleListChanged);
    CloudHandoffService.instance.removeListener(_onHandoffUpdate);
    AppSettings.instance.removeListener(_onSettingsChanged);
    FeatureGuideAnchorRegistry.instance.pendingGuideRequest.removeListener(_onPendingGuideRequest);
    _asyncFrameTabTimer?.cancel();
    HikerUiActionBatcher.disposeFor(this);
    _scrollController.dispose();
    _homeSearchController.dispose();
    _minusOneController.dispose();
    if (_currentRule != null) unawaited(RulePageCacheLifecycle.purgeTransientSearchVars(_currentRule!.title));
    unawaited(_jsEngine?.dispatchLifecycleEvent('onClose'));
    _jsEngine?.dispose();
    super.dispose();
  }

  void _enqueueHomeUiAction(HikerUiAction action) {
    HikerUiActionBatcher.enqueueFor(this, action, (batch) {
      if (!mounted || _pageStack.isEmpty) return;
      final updated = HikerUiActions.applyActions(_pageStack.last.items, batch);
      _mutateState(() {
        _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
      });
    });
  }

  bool get _isMinusOneOpen => _minusOneController.value > 0 || _minusOneController.status == AnimationStatus.forward;
  void _openMinusOnePanel() { _focusMemory.capture(); _minusOneController.animateTo(1.0, curve: Curves.easeOutCubic); }
  void _closeMinusOnePanel() { unawaited(_minusOneController.animateTo(0.0, curve: Curves.easeOutCubic).then((_) { if (mounted) setState(() {}); })); }
  void _toggleMinusOnePanel() => (_isMinusOneOpen || _minusOneController.status == AnimationStatus.forward) ? _closeMinusOnePanel() : _openMinusOnePanel();

  void _onHandoffUpdate() => _mutateState(() {});
  void _onRuleListChanged() => _refreshRulesList();

  void _onSettingsChanged() {
    _mutateState(() {});
    if (_pageStack.length > 1 &&
        _currentRule != null &&
        _pageStack.last.multiLineData == null &&
        AppSettings.instance.isAggregationEnabledForRule(_currentRule!.title)) {
      final top = _pageStack.last;
      if (!_tabProbingFrameIds.contains(top.sessionId) &&
          HomeDetailAggregationHelper.isAggregatableFrame(
            top,
            top.items,
            canPopStack: true,
            isFullscreenWebview: HomeInlinePlayerHost.isFullscreenWebviewFrame(top, top.items),
          )) {
        _tabProbingFrameIds.add(top.sessionId);
        HomeDetailAggregationHelper.extractForFrame(
          rule: _currentRule!,
          frame: top,
          items: top.items,
          detailCode: top.resolvedCode ?? top.inlineRule,
          preloadedHtml: top.parentHtml,
        ).then((payload) {
          if (mounted && payload != null && _pageStack.isNotEmpty && _pageStack.last.sessionId == top.sessionId) {
            _mutateState(() {
              _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(multiLineData: payload);
            });
          }
        }).whenComplete(() {
          _tabProbingFrameIds.remove(top.sessionId);
          if (mounted) _mutateState(() {});
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const destinations = [
      AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
      AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
      AdaptiveNavigationItem(icon: Icons.history_outlined, selectedIcon: Icons.history, label: '最近'),
      AdaptiveNavigationItem(icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: '设置'),
    ];

    final canPopStack = _pageStack.length > 1;
    final currentFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final isTv = DeviceProfile.isTv(context);
    final hasActiveInlinePlayer = _hasActiveInlinePlayer;
    final isCinemaDetail = HomeInlinePlayerHost.isCinemaDetailFrame(
      frame: currentFrame,
      items: currentFrame?.items ?? const <RuleItem>[],
      canPopStack: canPopStack,
      isTv: isTv,
      hasActiveInlinePlayer: hasActiveInlinePlayer,
    );
    final isImmersiveSubpage = HomeInlinePlayerHost.isImmersiveFrame(currentFrame, canPopStack: canPopStack);
    final isPureHome = _currentNavIndex == 0 && !canPopStack;
    final isDeepAppShell = isPureHome &&
        !isImmersiveSubpage &&
        _currentRule?.isDeepApp == true &&
        DeepAppPackage.isAppShellSourceJson(_currentRule?.sourceJson);
    final hideDeepAppSearch = _currentRule?.isDeepApp == true && DeepAppPackage.shouldHideHomeSearchForSourceJson(_currentRule?.sourceJson);
    final currentHomeItems = _pageStack.isNotEmpty ? _pageStack.last.items : const <RuleItem>[];
    final hasPureHomeImmersiveHero = isPureHome && !_isLoading && !isDeepAppShell && !hideDeepAppSearch &&
        ((_currentRule?.isDeepApp == true) ||
            (currentHomeItems.isNotEmpty &&
                ImmersiveHeroExtraction.extract(
                  currentHomeItems,
                  filterOptions: _currentRuleFilterOptions,
                  selectedFilterValue: _selectedFilterValue,
                ).hasImmersiveHero));
    final allowTopBleed = hasPureHomeImmersiveHero || isCinemaDetail;

    final Widget bodyWidget = switch (_currentNavIndex) {
      1 => SearchPage(rule: _currentRule),
      2 => FavoritesHistoryPage(
            currentRuleId: _currentRule?.id,
            onSelectRule: (rule) {
              setState(() => _currentNavIndex = 0);
              _switchRule(rule);
            },
          ),
      3 => const SyncPage(),
      _ => FeatureGuideAnchor(
          anchorId: FeatureGuideAnchors.homeViewport,
          child: TvFocusMemoryScope(controller: _focusMemory, scrollController: _scrollController,
            contextId: (currentFrame?.sessionId ?? _currentRule?.id ?? 'empty'),
            items: currentFrame?.items ?? const [], ready: !_isLoading && !(currentFrame?.isLoading ?? false),
            child: HomeSurfaceSlotHost(
              rules: _rules,
              currentRuleId: _currentRule?.id,
              onSwitchRule: _switchRule,
              fallback: _buildResponsiveViewport(allowTopBleed: allowTopBleed),
            )),
        ),
    };

    final String? currentTitle = switch (_currentNavIndex) {
      0 when canPopStack && _pageStack.isNotEmpty => PageTitleResolver.formatDesktopBreadcrumb(
          pageTitle: _pageStack.last.pageTitle.isNotEmpty ? _pageStack.last.pageTitle : _pageStack.last.parentItem?.title,
          ruleTitle: _currentRule?.title, defaultLabel: '子页面'),
      1 => '全网搜索',
      2 => '最近浏览',
      3 => '多端协同与设置',
      _ => null,
    };

    final screenWidth = MediaQuery.of(context).size.width;
    final double panelWidth = HomeMinusOneDrawer.panelWidthFor(screenWidth);

    return AnimatedBuilder(
      animation: _minusOneController,
      builder: (context, child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => _handlePopInvoked(didPop, canPopStack),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(excluding: _isMinusOneOpen, child: child!),
            HomeMinusOneDrawer(
              animation: _minusOneController,
              controller: _minusOneController,
              panelWidth: panelWidth,
              rules: _rules,
              currentRule: _currentRule,
              onSelectRule: (rule) { _closeMinusOnePanel(); _switchRule(rule); },
        onRefreshRules: _refreshRulesList,
        onOpenImport: () { _closeMinusOnePanel(); Navigator.of(context).push(MaterialPageRoute(builder: (routeCtx) => RulesManagerPage(onRuleSelected: (rule) { SafeNavigator.safePop(routeCtx); _switchRule(rule); }))); },
        onOpenCloudPassport: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudAuthSubpage())),
        onOpenSourceManagement: () { _closeMinusOnePanel(); Navigator.of(context).push(MaterialPageRoute(builder: (_) => SourceManagementPage(rules: _rules))); },
        onOpenSettings: () { _closeMinusOnePanel(); setState(() => _currentNavIndex = 3); },
        onOpenHistory: () { _closeMinusOnePanel(); setState(() => _currentNavIndex = 2); },
        onOpenDownloads: () { _closeMinusOnePanel(); Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage())); },
        onClose: _closeMinusOnePanel,
            ),
          ],
        ),
      ),
      child: TvNavigationScope(child: AdaptiveScaffold(
        currentIndex: _currentNavIndex,
        showTitleBar: (isPureHome || _currentNavIndex != 0) && !isImmersiveSubpage && !isDeepAppShell,
        showSearch: isPureHome && !isImmersiveSubpage && !isDeepAppShell && !hideDeepAppSearch,
        showMenuButton: (isPureHome || _currentNavIndex != 0) && !isImmersiveSubpage && !isDeepAppShell,
        showNavigationBar: false,
        useTopBarNavigation: true,
        extendBodyBehindTitleBar: allowTopBleed,
        isScrolledOverHero: _scrolledPastHero && _currentRule?.isDeepApp != true,
        title: (isPureHome || (isImmersiveSubpage && isCinemaDetail)) ? null : currentTitle,
        onBackTap: (_currentNavIndex == 0 && canPopStack) ? _popFrame : (_currentNavIndex != 0 ? () => setState(() => _currentNavIndex = 0) : null),
        onNavigationChanged: (idx) {
          if (idx != 0 && hasActiveInlinePlayer) {
            _inlineBridge.pause();
          }
          setState(() => _currentNavIndex = idx);
          if (idx == 0) {
            _refreshRulesList();
          } else {
            _closeMinusOnePanel();
          }
        },
        onBrandTap: _toggleDrawerFromNav,
        onMenuTap: _toggleDrawerFromNav,
        onSearchTap: () {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => SearchPage(rule: _currentRule)));
        },
        searchPlaceholder: _currentRule != null
            ? '在「${_currentRule!.title}」或全网搜索...'
            : '搜索小程序、影片、全网资源...',
        brandTooltip: '负一屏 · 小程序列表',
        destinations: destinations,
        body: bodyWidget,
      )),
    );
  }

  void _toggleDrawerFromNav() {
    if (_currentNavIndex != 0) {
      setState(() => _currentNavIndex = 0);
      _openMinusOnePanel();
    } else {
      _toggleMinusOnePanel();
    }
  }

  void _handlePopInvoked(bool didPop, bool canPopStack) {
    _lastPopTime = HomeMinusOneDrawer.handleBackNavigation(
      context,
      didPop: didPop,
      isMinusOneOpen: _isMinusOneOpen,
      closeMinusOne: _closeMinusOnePanel,
      currentNavIndex: _currentNavIndex,
      resetToHome: () => setState(() => _currentNavIndex = 0),
      canPopStack: canPopStack,
      tryInlinePlayerBack: () =>
          _hasActiveInlinePlayer && _inlineBridge.handleBack(),
      popFrame: _popFrame,
      tryReturnToHomeSurface: () {
        final homeRule = resolveActiveHomeSurfaceRule(_rules);
        if (homeRule == null || _currentRule?.id == homeRule.id) return false;
        _switchRule(homeRule);
        return true;
      },
      lastPopTime: _lastPopTime,
    );
  }
}
