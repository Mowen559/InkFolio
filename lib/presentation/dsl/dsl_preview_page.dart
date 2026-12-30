import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_page_lifecycle_helper.dart';
import '../../core/dsl/dsl_v2_action_helper.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/toolkits/builtin_toolkit_registry.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'deep_page_renderer.dart';
import 'dsl_portal_status_helper.dart';
import 'dsl_shell_widgets.dart';

export 'dsl_sandbox_preview_page.dart' show DslSandboxPreviewPage;

/// 首页内嵌原生微应用视口（原生支持全通顶巨幕、TV 遥控器寻焦、下拉刷新与触底自动无限滚动分页）
class DslEmbeddedPortalView extends StatefulWidget {
  final String sourceJson;
  final ScrollController? scrollController;
  final bool immersiveTopBleed;
  final VoidCallback? onOpenRuleDrawer;
  final DslIsolateExecutor? customExecutor;

  const DslEmbeddedPortalView({
    super.key,
    required this.sourceJson,
    this.scrollController,
    this.immersiveTopBleed = false,
    this.onOpenRuleDrawer,
    this.customExecutor,
  });

  @override
  State<DslEmbeddedPortalView> createState() => _DslEmbeddedPortalViewState();
}

class _DslEmbeddedPortalViewState extends State<DslEmbeddedPortalView> {
  late DeepAppPackage _pkg;
  late final DslIsolateExecutor _pipelineExecutor;
  late final DslActionExecutor _actionExecutor;
  final DslWebEmbedRegistry _webRegistry = DslWebEmbedRegistry();
  late final ValueNotifier<Map<String, dynamic>> _appStateNotifier;
  late String _pageKey;
  Map<String, dynamic> _state = {};
  Map<String, dynamic> _form = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  DslPaginationSpec? _activeFeed;
  CancelToken? _cancelToken;
  int _epoch = 0;

  String? _parseError;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = widget.customExecutor ??
        DslIsolateExecutor(
          appResolver: DslAppRepository.resolveAppById,
          capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
        );
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor, webRegistry: _webRegistry);
    _appStateNotifier = ValueNotifier<Map<String, dynamic>>({});
    _appStateNotifier.addListener(_onAppStateChanged);
    _loadPackage();
    _appStateNotifier.value = Map<String, dynamic>.from(_pkg.appState);
    _bootInitial(fromInitState: true);
  }

  void _onAppStateChanged() {
    if (mounted) setState(() {});
  }

  void _loadPackage() {
    _parseError = null;
    try {
      dynamic decoded = jsonDecode(widget.sourceJson);
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is! Map) throw const FormatException('DSL 包根节点不是对象');
      _pkg = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(
        DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded)),
      );
      final pages = _pkg.mobilePages;
      _pageKey = pages.isEmpty ? '' : (pages.containsKey(_pkg.entryPage) ? _pkg.entryPage : pages.keys.first);
    } catch (e) {
      _parseError = '$e';
      _pkg = const DeepAppPackage(id: 'invalid-pkg', name: '规则异常', version: 1, entryPage: 'home', pages: {});
      _pageKey = '';
    }
  }

  @override
  void didUpdateWidget(covariant DslEmbeddedPortalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceJson != widget.sourceJson) {
      _loadPackage();
      _form = {};
      _appStateNotifier.value = Map<String, dynamic>.from(_pkg.appState);
      _bootInitial(bypassCache: true);
    }
  }

  void _bootInitial({bool bypassCache = false, bool fromInitState = false}) {
    final pageDef = _pkg.mobilePages[_pageKey];
    if (pageDef == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    final myEpoch = ++_epoch;
    if (bypassCache) _pipelineExecutor.evictPipelineCache(_pkg.id);

    _state = Map<String, dynamic>.from(pageDef.state);
    _hasMore = true;
    _loadingMore = false;
    _loadError = null;
    _pipelineExecutor.clearDiagnostic();
    _activeFeed = DslV2ActionHelper.resolvePagePagination(_pkg, pageDef, _state);

    if (pageDef.onLoad.isNotEmpty) {
      if (fromInitState) {
        _loading = true;
      } else {
        setState(() => _loading = true);
      }
      DslPageLifecycleHelper.seedInitialStateWithPrefs(_pkg, _state).then((seeded) async {
        if (!mounted || myEpoch != _epoch) return;
        _state = seeded;
        await _actionExecutor.executeActions(
          actions: pageDef.onLoad,
          pkg: _pkg,
          state: _state,
          appState: _appStateNotifier.value,
          route: const {},
          form: _form,
          cancelToken: _cancelToken,
          onOpenRuleDrawer: widget.onOpenRuleDrawer,
          onSourcesChanged: _refreshSourcesAndFeed,
          onStateUpdated: (next) {
            if (mounted && myEpoch == _epoch) setState(() => _state = next);
          },
          onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
          onNavigate: (p, m) => _openSubPage(p, m),
          onNavigateEx: (p, m, mode, onRet) => _openSubPage(p, m, mode: mode, onReturn: onRet),
          onNavigateApp: _openExternalApp,
        );
      }).catchError((e, st) {
        debugPrint('[DslEmbeddedPortalView] onLoad error (${_pkg.id}): $e\n$st');
        if (mounted && myEpoch == _epoch) setState(() => _loadError = '$e');
      }).whenComplete(() {
        if (mounted && myEpoch == _epoch) setState(() => _loading = false);
      });
    }
  }

  Future<void> _handlePullToRefresh() async {
    if (_activeFeed == null) return;
    final myEpoch = ++_epoch;
    setState(() {
      _hasMore = true;
      _loadingMore = false;
    });
    try {
      final nextState = await DslPageLifecycleHelper.runPullToRefresh(
        pkg: _pkg,
        spec: _activeFeed!,
        executor: _pipelineExecutor,
        state: _state,
        appState: _appStateNotifier.value,
        route: const {},
        form: _form,
        cancelToken: _cancelToken,
      );
      if (mounted && myEpoch == _epoch && nextState != null) setState(() => _state = nextState);
    } catch (_) {}
  }

  Future<void> _handleLoadMore() async {
    if (_loading || _loadingMore || !_hasMore || _activeFeed == null) return;
    if (_activeFeed!.mode == 'page' && !_state.containsKey(_activeFeed!.paramKey)) return;
    final myEpoch = _epoch;
    setState(() => _loadingMore = true);
    try {
      final out = await DslPageLifecycleHelper.runLoadMore(
        pkg: _pkg,
        spec: _activeFeed!,
        executor: _pipelineExecutor,
        state: _state,
        appState: _appStateNotifier.value,
        route: const {},
        form: _form,
        cancelToken: _cancelToken,
      );
      if (mounted && myEpoch == _epoch) {
        setState(() {
          _state = out.nextState;
          _hasMore = out.hasMore;
        });
      }
    } catch (_) {
    } finally {
      if (mounted && myEpoch == _epoch) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openSubPage(String targetPage, Map<String, dynamic> params, {String mode = 'push', List<Map<String, dynamic>>? onReturn}) async {
    if (!_pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    if (mode != 'replace' && targetPage == _pageKey && params.isEmpty) { _bootInitial(bypassCache: true); return; }
    final routeKey = SafeNavigator.deepAppRouteKey(_pkg.id, targetPage, params);
    final route = MaterialPageRoute<dynamic>(
      settings: const RouteSettings(name: '/deep_app'),
      builder: (_) => DeepAppHostPage(pkg: _pkg, initialPage: targetPage, routeParams: params, customExecutor: _pipelineExecutor, sharedAppState: _appStateNotifier),
    );
    final Future<dynamic> navFuture = mode == 'replace'
        ? SafeNavigator.pushReplacementUnique(context, route, dedupeKey: routeKey)
        : SafeNavigator.pushUnique(context, route, dedupeKey: routeKey);
    final res = await navFuture;
    if (!mounted) return;
    final eventPayload = {'result': res is Map ? Map<String, dynamic>.from(res) : res};
    if (onReturn != null && onReturn.isNotEmpty) {
      await _actionExecutor.executeActions(
        actions: onReturn,
        pkg: _pkg,
        state: _state,
        appState: _appStateNotifier.value,
        route: const {},
        form: _form,
        event: eventPayload,
        cancelToken: _cancelToken,
        onStateUpdated: (next) => mounted ? setState(() => _state = next) : null,
        onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
        onNavigate: (p, m) => _openSubPage(p, m),
      );
    }
    final pageDef = _pkg.mobilePages[_pageKey];
    if (pageDef != null && pageDef.onResume.isNotEmpty) {
      await _actionExecutor.executeActions(
        actions: pageDef.onResume,
        pkg: _pkg,
        state: _state,
        appState: _appStateNotifier.value,
        route: const {},
        form: _form,
        event: eventPayload,
        cancelToken: _cancelToken,
        onStateUpdated: (next) => mounted ? setState(() => _state = next) : null,
        onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
        onNavigate: (p, m) => _openSubPage(p, m),
      );
      return;
    }
    if (!_pkg.isV2Contract && (onReturn == null || onReturn.isEmpty)) {
      await _refreshLocalCollectionsQuietly();
    }
  }

  Future<void> _refreshSourcesAndFeed() async {
    _pipelineExecutor.evictPipelineCache(_pkg.id);
    final prefs = await DslHostBridge.loadAppPrefs(_pkg.id);
    if (!mounted) return;
    final savedSourceId = '${prefs['activeSourceId'] ?? ''}'.trim();
    var working = {
      ..._state,
      'prefs': prefs,
      if (savedSourceId.isEmpty && _state.containsKey('activeSourceId')) 'activeSourceId': 'auto',
    };
    setState(() => _state = working);

    final runPipes = <String>[];
    for (final entry in _pkg.pipelines.entries) {
      final hasInstalledRules = entry.value.any((s) => s['op'] == 'hostQuery' && s['target'] == 'installedRules');
      if (hasInstalledRules || entry.key == 'loadSources' || entry.key == 'fetchSources') {
        runPipes.add(entry.key);
      }
    }
    for (final pipeName in runPipes) {
      try {
        final out = await _pipelineExecutor.execute(_pkg, pipeName, {'state': working, 'route': const {}, 'form': _form}, bypassCache: true);
        if (out.data is List) working = {...working, 'sources': out.data};
      } catch (_) {}
    }
    for (final p in ['fetchCategories', if (_activeFeed != null) _activeFeed!.pipeline]) {
      if (!_pkg.pipelines.containsKey(p)) continue;
      try {
        final out = await _pipelineExecutor.execute(_pkg, p, {'state': working, 'route': const {}, 'form': _form}, bypassCache: true);
        if (p == 'fetchCategories' && out.data is List) {
          working = {...working, 'categories': out.data};
        } else if (_activeFeed != null && p == _activeFeed!.pipeline) {
          working = DslActionExecutor.writeStatePath(working, _activeFeed!.assignTo, out.data);
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _state = working);
  }

  Future<void> _refreshLocalCollectionsQuietly() async {
    final patch = <String, dynamic>{};
    for (final entry in const {'loadFavorites': 'favorites', 'loadHistory': 'history', 'loadTracking': 'tracking'}.entries) {
      if (!_pkg.pipelines.containsKey(entry.key)) continue;
      try {
        final out = await _pipelineExecutor.execute(
          _pkg,
          entry.key,
          {'state': _state, 'route': const {}, 'form': _form},
          bypassCache: true,
        );
        patch[entry.value] = out.data;
      } catch (_) {}
    }
    if (mounted && patch.isNotEmpty) {
      setState(() => _state = {..._state, ...patch});
    }
  }

  Future<bool> _openExternalApp(String appId, String targetPage, Map<String, dynamic> params) async {
    final lockKey = 'nav:${SafeNavigator.deepAppRouteKey(appId, targetPage, params)}';
    final opened = await SafeNavigator.runWithNavLock<bool>(lockKey, () async {
      final targetPkg = await DslAppRepository.resolveAppById(appId);
      if (!mounted) return false;
      if (targetPkg == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('未找到目标小程序「$appId」，请先安装或启用对应规则')));
        return false;
      }
      final effectivePage = targetPkg.mobilePages.containsKey(targetPage) ? targetPage : targetPkg.entryPage;
      await SafeNavigator.pushUnique(
        context,
        MaterialPageRoute(settings: const RouteSettings(name: '/deep_app'), builder: (_) => DeepAppHostPage(pkg: targetPkg, initialPage: effectivePage, routeParams: params)),
        dedupeKey: SafeNavigator.deepAppRouteKey(targetPkg.id, effectivePage, params),
      );
      return true;
    });
    if (opened != true) return false;
    _pipelineExecutor.evictPipelineCache(_pkg.id, 'loadNetdiskAccounts');
    _pipelineExecutor.evictPipelineCache('toolkit-netdisk-accounts');
    if (mounted && _pkg.pipelines.containsKey('loadNetdiskAccounts')) {
      try {
        final out = await _pipelineExecutor.execute(
          _pkg,
          'loadNetdiskAccounts',
          {'state': _state, 'route': const {}, 'form': _form},
          bypassCache: true,
        );
        if (mounted) {
          setState(() => _state = {..._state, 'netdiskAccounts': out.data});
        }
      } catch (_) {}
    }
    return true;
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _appStateNotifier.removeListener(_onAppStateChanged);
    _appStateNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_parseError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('原生微应用解析异常: $_parseError')));
    }
    final pageDef = _pkg.mobilePages[_pageKey];
    if (pageDef == null) {
      return const Center(child: Text('当前原生规则无移动端页面'));
    }
    final canAutoInfinite = _activeFeed != null && (_activeFeed!.mode == 'cursor' || _state.containsKey(_activeFeed!.paramKey));

    final renderer = DeepPageRenderer(
      pkg: _pkg,
      root: pageDef.root,
      state: _state,
      appState: _appStateNotifier.value,
      form: _form,
      loading: _loading,
      loadingMore: _loadingMore,
      hasMore: _hasMore,
      autoInfiniteScroll: canAutoInfinite,
      immersiveTopBleed: widget.immersiveTopBleed && !_pkg.isAppShell,
      scrollController: widget.scrollController,
      webRegistry: _webRegistry,
      onRefresh: canAutoInfinite ? _handlePullToRefresh : null,
      onReachBottom: canAutoInfinite ? _handleLoadMore : null,
      onFormChanged: (f, v) => setState(() => _form = {..._form, f: v}),
      onQueryPipeline: (p, {extraState}) => _pipelineExecutor.execute(
        _pkg,
        p,
        {'state': {..._state, ...?extraState}, 'appState': _appStateNotifier.value, 'route': const {}, 'form': _form},
        cancelToken: _cancelToken,
      ).then((o) => o.data),
      onTriggerActions: (acts, {item, index, event}) {
        final explicit = DslV2ActionHelper.resolvePagePagination(_pkg, pageDef, _state);
        final inferred = explicit ?? (!_pkg.isV2Contract ? () {
          final f = DslActionExecutor.inferFeedFromActions(acts);
          return f == null ? null : DslPaginationSpec(pipeline: f.pipeline, assignTo: f.assignTo);
        }() : null);
        if (inferred != null) {
          _activeFeed = inferred;
          _hasMore = true;
        }
        final myEpoch = ++_epoch;
        setState(() {
          _loading = true;
          _loadingMore = false;
          _loadError = null;
          _pipelineExecutor.clearDiagnostic();
        });
        _actionExecutor
            .executeActions(
              actions: acts,
              pkg: _pkg,
              state: _state,
              appState: _appStateNotifier.value,
              route: const {},
              form: _form,
              item: item,
              index: index,
              event: event,
              cancelToken: _cancelToken,
              uiContext: context,
              onOpenRuleDrawer: widget.onOpenRuleDrawer,
              onSourcesChanged: _refreshSourcesAndFeed,
              onStateUpdated: (next) {
                if (mounted && myEpoch == _epoch) setState(() => _state = next);
              },
              onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
              onNavigate: (p, m) => _openSubPage(p, m),
              onNavigateEx: (p, m, _, onRet) => _openSubPage(p, m, onReturn: onRet),
              onNavigateApp: _openExternalApp,
            )
            .catchError((e, st) {
              debugPrint('[DslEmbeddedPortalView] action error (${_pkg.id}): $e\n$st');
              if (mounted && myEpoch == _epoch) setState(() => _loadError = '$e');
            })
            .whenComplete(() {
              if (mounted && myEpoch == _epoch) setState(() => _loading = false);
            });
      },
    );

    final hasData = DslPortalStatusHelper.hasLoadedListContent(_state, _appStateNotifier.value);
    final silentDiag = (!hasData && !DslPortalStatusHelper.actionsHandleErrorsSelf(pageDef.onLoad))
        ? _pipelineExecutor.lastFailureDiagnostic
        : null;
    final effectiveError = _loadError ?? silentDiag;
    final emptyAfterLoad = DslPortalStatusHelper.shouldShowEmptyPortalPill(
      pkg: _pkg,
      pageDef: pageDef,
      state: _state,
      appState: _appStateNotifier.value,
      loading: _loading,
      effectiveError: effectiveError,
    );
    final showStatusPill = effectiveError != null || emptyAfterLoad;

    return DslSourceMutationScope(
      appId: _pkg.id,
      onSourcesChanged: _refreshSourcesAndFeed,
      child: Stack(
        fit: StackFit.expand,
        children: [
          renderer,
          if (_pkg.isAppShell)
            DslShellWindowBar(
              onOpenRuleDrawer: widget.onOpenRuleDrawer,
              enableDragBar: !_pkg.isViewportBrowserShell,
              top: _pkg.isViewportBrowserShell ? 7 : 0,
            ),
          if (showStatusPill)
            DslPortalStatusPill(
              effectiveError: effectiveError,
              onRetry: () => _bootInitial(bypassCache: true),
            ),
        ],
      ),
    );
  }
}
