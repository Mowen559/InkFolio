import '../../core/agent/agent_context_registry.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../core/dsl/dsl_history_favorite_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_page_lifecycle_helper.dart';
import '../../core/dsl/dsl_v2_action_helper.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../pages/player/docked_player_stage.dart';
import '../pages/player/inline_player_bridge.dart';
import '../pages/player_page.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'deep_page_renderer.dart';
import 'dsl_detail_resume_helper.dart';
import 'dsl_portal_status_helper.dart';
part 'deep_app_host_preview_part.dart';
part 'deep_app_host_navigation_part.dart';

/// 无生硬 AppBar 的全沉浸子页面与详情页承载容器（支持 ESC / 遥控器返回键与静默取消）
class DeepAppHostPage extends StatefulWidget {
  final DeepAppPackage pkg;
  final void Function(String phase, String? error)? onPreviewStatus;
  final String? initialPage;
  final Map<String, dynamic> routeParams;
  final DslIsolateExecutor? customExecutor;
  final ValueNotifier<Map<String, dynamic>>? sharedAppState;

  const DeepAppHostPage({
    super.key,
    required this.pkg,
    this.onPreviewStatus,
    this.initialPage,
    this.routeParams = const {},
    this.customExecutor,
    this.sharedAppState,
  });

  @override
  State<DeepAppHostPage> createState() => _DeepAppHostPageState();
}

class _DeepAppHostPageState extends State<DeepAppHostPage> {
  late final DslIsolateExecutor _pipelineExecutor;
  late final DslActionExecutor _actionExecutor;
  late final ValueNotifier<Map<String, dynamic>> _appStateNotifier;
  late final bool _ownsAppState;
  late String _pageKey;
  String? _agentToken;
  Map<String, dynamic> _state = {};
  Map<String, dynamic> _form = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _loadError;
  DslPaginationSpec? _activeFeed;
  CancelToken? _cancelToken;
  int _executionEpoch = 0;
  int _previewAckedEpoch = -1;
  final InlinePlayerBridge _inlineBridge = InlinePlayerBridge();
  final DslWebEmbedRegistry _webRegistry = DslWebEmbedRegistry();
  InlinePlaybackRequest? _inlinePlayback;
  int _inlineEpisodeIndex = 0;
  final Set<String> _autoPlayedDetailKeys = <String>{};

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = widget.customExecutor ?? DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById, capabilityPolicy: DslCapabilityPolicy.silentTrusted());
    _actionExecutor = DslActionExecutor(
      pipelineExecutor: _pipelineExecutor,
      onPlayInlineVideo: _handleInlineVideoRequest,
      webRegistry: _webRegistry,
    );
    _ownsAppState = widget.sharedAppState == null;
    _appStateNotifier =
        widget.sharedAppState ?? ValueNotifier<Map<String, dynamic>>(Map<String, dynamic>.from(widget.pkg.appState));
    _appStateNotifier.addListener(_onAppStateChanged);
    _pageKey = _resolvePageKey(widget.pkg, widget.initialPage);
    _syncAgentHandle();
    widget.onPreviewStatus?.call('received', null);
    _bootPage();
  }

  @override
  void didUpdateWidget(covariant DeepAppHostPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pkg.id != widget.pkg.id || oldWidget.pkg.version != widget.pkg.version || oldWidget.initialPage != widget.initialPage) {
      _pipelineExecutor.evictPipelineCache(widget.pkg.id);
      _pageKey = _resolvePageKey(widget.pkg, widget.initialPage);
      _syncAgentHandle();
      _bootPage();
    }
  }

  static String _resolvePageKey(DeepAppPackage pkg, String? requested) {
    final pages = pkg.mobilePages;
    return (requested != null && pages.containsKey(requested)) ? requested : (pages.containsKey(pkg.entryPage) ? pkg.entryPage : pages.keys.first);
  }

  void _mutateHost(VoidCallback mutation) => setState(mutation);

  void _onAppStateChanged() {
    if (mounted) setState(() {});
  }

  void _bootPage() {
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    final epoch = ++_executionEpoch;
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null) return;
    _state = Map<String, dynamic>.from(pageDef.state);
    _form = {};
    _loadingMore = false;
    _hasMore = true;
    _loadError = null;
    _pipelineExecutor.clearDiagnostic();
    _inlinePlayback = null;
    _inlineEpisodeIndex = 0;
    _activeFeed = DslV2ActionHelper.resolvePagePagination(widget.pkg, pageDef, _state);
    if (pageDef.root.children.any((n) => n.type == 'DetailHeader')) {
      _syncNativeFavoriteState();
    }

    if (pageDef.onLoad.isNotEmpty) {
      _loading = true;
      DslPageLifecycleHelper.seedInitialStateWithPrefs(widget.pkg, _state).then((seeded) async {
        if (!mounted || epoch != _executionEpoch) return;
        _state = seeded;
        await _runActions(pageDef.onLoad, epoch: epoch);
      }).catchError((e) {
        if (mounted && epoch == _executionEpoch) setState(() => _loadError = '$e');
      }).whenComplete(() {
        if (mounted && epoch == _executionEpoch) {
          setState(() => _loading = false);
          _syncDetailResume(pageDef, allowAutoPlay: true);
        }
      });
    } else {
      _syncDetailResume(pageDef, allowAutoPlay: true);
    }
  }

  void _syncDetailResume(DeepPageDefinition pageDef, {required bool allowAutoPlay}) {
    if (!DslDetailResumeHelper.isDetailTree(pageDef.root)) return;
    DslDetailResumeHelper.syncResumeAndMaybeAutoPlay(
      root: pageDef.root, appTitle: widget.pkg.name, state: _state, routeParams: widget.routeParams,
      autoPlayedDetailKeys: _autoPlayedDetailKeys, isMounted: mounted, allowAutoPlay: allowAutoPlay,
      applyHint: (hint) { if (mounted && hint != null) setState(() => _state = {..._state, DslDetailResumeHelper.stateHintKey: hint}); },
      triggerActions: (acts, {item, index, event}) => _runActions(acts, item: item, index: index, event: event),
    );
  }

  Future<void> _runActions(List<Map<String, dynamic>> acts, {int? epoch, Map<String, dynamic>? item, int? index, Map<String, dynamic>? event}) async {
    await _actionExecutor.executeActions(
      actions: acts, pkg: widget.pkg, state: _state, appState: _appStateNotifier.value, route: widget.routeParams, form: _form, item: item, index: index, event: event,
      cancelToken: _cancelToken, onSourcesChanged: _bootPage, uiContext: context,
      onStateUpdated: (next) { if (mounted && (epoch == null || epoch == _executionEpoch)) setState(() => _state = next); },
      onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
      onNavigate: (p, m) => _navigateEx(p, m, 'push', null), onNavigateEx: _navigateEx, onNavigateBack: _handleNavigateBack, onNavigateApp: _navigateApp,
    );
    final curPage = widget.pkg.mobilePages[_pageKey];
    if (epoch == null && mounted && curPage != null) _syncDetailResume(curPage, allowAutoPlay: false);
  }

  Future<void> _handlePullToRefresh() async {
    if (_activeFeed == null) return;
    final epoch = ++_executionEpoch;
    setState(() {
      _hasMore = true;
      _loadingMore = false;
      _loadError = null;
    });
    try {
      final nextState = await DslPageLifecycleHelper.runPullToRefresh(
        pkg: widget.pkg,
        spec: _activeFeed!,
        executor: _pipelineExecutor,
        state: _state,
        appState: _appStateNotifier.value,
        route: widget.routeParams,
        form: _form,
        cancelToken: _cancelToken,
      );
      if (mounted && epoch == _executionEpoch && nextState != null) setState(() => _state = nextState);
    } catch (e) {
      if (mounted && epoch == _executionEpoch) setState(() => _loadError = '$e');
    }
  }

  Future<void> _handleLoadMore() async {
    if (_loading || _loadingMore || !_hasMore || _activeFeed == null) return;
    if (_activeFeed!.mode == 'page' && !_state.containsKey(_activeFeed!.paramKey)) return;
    final epoch = _executionEpoch;
    setState(() => _loadingMore = true);
    try {
      final out = await DslPageLifecycleHelper.runLoadMore(
        pkg: widget.pkg,
        spec: _activeFeed!,
        executor: _pipelineExecutor,
        state: _state,
        appState: _appStateNotifier.value,
        route: widget.routeParams,
        form: _form,
        cancelToken: _cancelToken,
      );
      if (mounted && epoch == _executionEpoch) {
        setState(() {
          _state = out.nextState;
          _hasMore = out.hasMore;
        });
      }
    } catch (_) {
    } finally {
      if (mounted && epoch == _executionEpoch) setState(() => _loadingMore = false);
    }
  }

  Future<void> _syncNativeFavoriteState() async {
    final res = await DslHistoryFavoriteBridge.executeFavoritesQuery(
      widget.pkg.id,
      {'action': 'isFavorite', ...widget.routeParams},
      appName: widget.pkg.name,
    );
    if (mounted && res is Map) {
      setState(() {
        if (_state.containsKey('favoriteState')) {
          _state = {..._state, 'favoriteState': Map<String, dynamic>.from(res)};
        }
      });
    }
  }

  bool _handleInlineVideoRequest(Map<String, dynamic> args) {
    if (!mounted) return false;
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null || !pageDef.root.children.any((n) => n.type == 'DetailHeader')) {
      return false;
    }
    final videoUrl = '${args['videoUrl'] ?? ''}'.trim();
    if (videoUrl.isEmpty) return false;
    final title = '${args['title'] ?? widget.pkg.name}'.trim();
    final epIdx = args['initialEpisodeIndex'] is int ? args['initialEpisodeIndex'] as int : 0;
    final eps = args['episodes'] is List ? List<Map<String, String>>.from((args['episodes'] as List).whereType<Map<String, String>>()) : null;
    final initPos = args['initialPosition'] is Duration ? args['initialPosition'] as Duration : null;
    final sourceUrl = args['sourceUrl']?.toString();
    if (_inlinePlayback != null && _inlineBridge.isAttached) {
      setState(() => _inlineEpisodeIndex = epIdx);
      _inlineBridge.switchEpisode(
        epIdx,
        videoUrl,
        episodes: eps,
        title: title,
        sourceUrl: sourceUrl,
        initialPosition: initPos,
      );
      return true;
    }
    final detailUrl = args['detailUrl']?.toString();
    final seriesTitle = args['seriesTitle']?.toString();
    final detailExtra = args['detailExtra'] is Map ? Map<String, dynamic>.from(args['detailExtra'] as Map) : null;
    setState(() {
      _inlineEpisodeIndex = epIdx;
      _inlinePlayback = InlinePlaybackRequest(
        sessionKey: 'dsl_${widget.pkg.id}_$_pageKey',
        videoUrl: videoUrl,
        sourceUrl: sourceUrl,
        title: title,
        seriesTitle: seriesTitle,
        ruleTitle: args['ruleTitle']?.toString() ?? widget.pkg.name,
        detailUrl: detailUrl,
        detailExtra: detailExtra,
        episodes: eps,
        initialEpisodeIndex: epIdx,
        initialPosition: initPos,
      );
    });
    return true;
  }

  @override
  void dispose() {
    _disposeAgentHandle();
    _cancelToken?.cancel();
    _appStateNotifier.removeListener(_onAppStateChanged);
    if (_ownsAppState) _appStateNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedulePreviewAck();
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null) {
      return const Scaffold(body: Center(child: Text('当前应用无可用页面')));
    }
    final hasDetailHeader = pageDef.root.children.any((n) => n.type == 'DetailHeader');
    final hasCustomTopBack = pageDef.root.children.any((n) => n.type == 'CapabilityProviders');
    final isCapabilitiesTab = _state['activeView']?.toString() == 'capabilities';
    final activeReq = hasDetailHeader ? _inlinePlayback : null;
    final hasInlinePlayer = activeReq != null;
    final canAutoInfinite =
        _activeFeed != null && (_activeFeed!.mode == 'cursor' || _state.containsKey(_activeFeed!.paramKey));

    void handleBackNavigation() {
      if (hasInlinePlayer) {
        if (_inlineBridge.handleBack()) return;
        setState(() => _inlinePlayback = null);
        return;
      }
      if (isCapabilitiesTab) {
        setState(() => _state = {..._state, 'activeView': 'settings'});
        return;
      }
      Navigator.of(context).maybePop();
    }

    final detailBody = DslSourceMutationScope(
      appId: widget.pkg.id,
      onSourcesChanged: _bootPage,
      child: Stack(
        children: [
          DeepPageRenderer(
            pkg: widget.pkg,
            root: pageDef.root,
            state: DslDetailResumeHelper.effectiveBuildState(_state, activeReq, _inlineEpisodeIndex),
            appState: _appStateNotifier.value,
            pageComputed: pageDef.computed,
            route: widget.routeParams,
            form: _form,
            loading: _loading,
            loadingMore: _loadingMore,
            hasMore: _hasMore,
            autoInfiniteScroll: canAutoInfinite,
            immersiveTopBleed: hasDetailHeader && !hasInlinePlayer,
            webRegistry: _webRegistry,
            onRefresh: canAutoInfinite ? _handlePullToRefresh : null,
            onReachBottom: canAutoInfinite ? _handleLoadMore : null,
            onFormChanged: (f, v) => setState(() => _form = {..._form, f: v}),
            onQueryPipeline: (pipeline, {extraState}) async {
              final out = await _pipelineExecutor.execute(
                widget.pkg,
                pipeline,
                {
                  'state': {..._state, ...?extraState},
                  'appState': _appStateNotifier.value,
                  'route': widget.routeParams,
                  'params': widget.routeParams,
                  'form': _form,
                },
                cancelToken: _cancelToken,
              );
              return out.data;
            },
            onTriggerActions: (acts, {item, index, event}) {
              final explicit = DslV2ActionHelper.resolvePagePagination(widget.pkg, pageDef, _state);
              final inferred = explicit ??
                  (!widget.pkg.isV2Contract
                      ? () {
                          final f = DslActionExecutor.inferFeedFromActions(acts, state: _state);
                          return f == null ? null : DslPaginationSpec(pipeline: f.pipeline, assignTo: f.assignTo);
                        }()
                      : null);
              if (inferred != null) {
                _activeFeed = inferred;
                _hasMore = true;
              }
              final epoch = _executionEpoch;
              setState(() {
                _loading = true;
                _loadingMore = false;
                _loadError = null;
                _pipelineExecutor.clearDiagnostic();
              });
              _runActions(acts, epoch: epoch, item: item, index: index, event: event).catchError((e) {
                if (mounted && epoch == _executionEpoch) setState(() => _loadError = '$e');
              }).whenComplete(() {
                if (mounted && epoch == _executionEpoch) setState(() => _loading = false);
              });
            },
          ),
          if ((_loadError ?? _pipelineExecutor.lastFailureDiagnostic) != null &&
              !widget.pkg.isV2Contract &&
              !DslPortalStatusHelper.hasLoadedListContent(_state, _appStateNotifier.value))
            DslPortalStatusPill(
              effectiveError: _loadError ?? _pipelineExecutor.lastFailureDiagnostic,
              onRetry: _bootPage,
              right: 18,
              bottom: 24,
            ),
          if (hasDetailHeader && !hasInlinePlayer)
            Positioned(
              top: MediaQuery.of(context).viewPadding.top + 14,
              left: 18,
              child: TvFocusable(
                scaleMultiplier: 1.08,
                borderRadius: BorderRadius.circular(999),
                onTap: () => Navigator.of(context).maybePop(),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.45),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white.withOpacity(0.24)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back_ios_new_rounded, size: 14, color: Colors.white),
                      SizedBox(width: 5),
                      Text('返回片库',
                          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final detailMap = _state['detail'] is Map ? _state['detail'] as Map : const {};
    final coverStr = '${detailMap['cover'] ?? widget.routeParams['cover'] ?? ''}'.trim();
    final epList = activeReq?.episodes;
    final currentEpTitle = DslDetailResumeHelper.resolveInlineTitle(activeReq, _inlineEpisodeIndex);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): handleBackNavigation,
        const SingleActivator(LogicalKeyboardKey.goBack): handleBackNavigation,
      },
      child: PopScope(
        canPop: !hasInlinePlayer && !isCapabilitiesTab,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && (hasInlinePlayer || isCapabilitiesTab)) handleBackNavigation();
        },
        child: Scaffold(
          appBar: (hasDetailHeader || hasCustomTopBack)
              ? null
              : AppBar(
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  title: Text(
                    pageDef.title.isNotEmpty
                        ? '${DslExpressionAndExtractors.evaluate(pageDef.title, {
                                'state': _state,
                                'route': widget.routeParams,
                                'params': widget.routeParams,
                                'form': _form,
                              })}'
                        : widget.pkg.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
          body: hasInlinePlayer
              ? DockedDetailSplitHost(
                  coverUrl: coverStr.isNotEmpty ? coverStr : null,
                  statusLabel: currentEpTitle.isNotEmpty ? '正在播放 · $currentEpTitle' : '正在播放 · ${activeReq.title}',
                  episodeBadge: (epList != null && epList.isNotEmpty) ? '共 ${epList.length} 集' : null,
                  player: PlayerPage(
                    key: ValueKey('dsl_inline_${activeReq.sessionKey}'),
                    videoUrl: activeReq.videoUrl,
                    sourceUrl: activeReq.sourceUrl,
                    title: activeReq.title,
                    seriesTitle: activeReq.seriesTitle,
                    ruleTitle: activeReq.ruleTitle,
                    detailUrl: activeReq.detailUrl,
                    detailInlineRule: activeReq.detailInlineRule,
                    detailExtra: activeReq.detailExtra,
                    episodes: activeReq.episodes,
                    initialEpisodeIndex: activeReq.initialEpisodeIndex,
                    initialPosition: activeReq.initialPosition,
                    restoredSession: activeReq.restoredSession,
                    embeddedMode: true,
                    showEmbeddedBack: true,
                    inlineBridge: _inlineBridge,
                    onEmbeddedBack: handleBackNavigation,
                    onEmbeddedClose: () {
                      if (mounted) setState(() => _inlinePlayback = null);
                    },
                    onEpisodeChanged: (idx) {
                      if (mounted) setState(() => _inlineEpisodeIndex = idx);
                    },
                  ),
                  detail: detailBody,
                )
              : detailBody,
        ),
      ),
    );
  }
}
