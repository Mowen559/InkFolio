import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../core/dsl/dsl_history_favorite_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_page_lifecycle_helper.dart';
import '../../core/dsl/dsl_v2_action_helper.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'deep_page_renderer.dart';

/// 无生硬 AppBar 的全沉浸子页面与详情页承载容器（支持 ESC / 遥控器返回键与静默取消）
class DeepAppHostPage extends StatefulWidget {
  final DeepAppPackage pkg;
  final String? initialPage;
  final Map<String, dynamic> routeParams;
  final DslIsolateExecutor? customExecutor;
  final ValueNotifier<Map<String, dynamic>>? sharedAppState;

  const DeepAppHostPage({
    super.key,
    required this.pkg,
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
  Map<String, dynamic> _state = {};
  Map<String, dynamic> _form = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _isFavorited = false;
  String? _loadError;
  DslPaginationSpec? _activeFeed;
  CancelToken? _cancelToken;
  int _executionEpoch = 0;

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = widget.customExecutor ?? DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor);
    _ownsAppState = widget.sharedAppState == null;
    _appStateNotifier = widget.sharedAppState ?? ValueNotifier<Map<String, dynamic>>(Map<String, dynamic>.from(widget.pkg.appState));
    _appStateNotifier.addListener(_onAppStateChanged);
    final pages = widget.pkg.mobilePages;
    _pageKey = (widget.initialPage != null && pages.containsKey(widget.initialPage))
        ? widget.initialPage!
        : (pages.containsKey(widget.pkg.entryPage) ? widget.pkg.entryPage : pages.keys.first);
    _bootPage();
  }

  void _onAppStateChanged() {
    if (mounted) setState(() {});
  }

  Future<bool> _navigateApp(String appId, String targetPage, Map<String, dynamic> params) async {
    final targetPkg = await DslAppRepository.resolveAppById(appId);
    if (!mounted) return false;
    if (targetPkg == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('未找到目标小程序「$appId」，请先安装或启用对应规则')),
      );
      return false;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: targetPkg,
          initialPage: targetPage,
          routeParams: params,
        ),
      ),
    );
    return true;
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
        if (mounted && epoch == _executionEpoch) setState(() => _loading = false);
      });
    }
  }

  Future<void> _runActions(
    List<Map<String, dynamic>> acts, {
    int? epoch,
    Map<String, dynamic>? item,
    int? index,
    Map<String, dynamic>? event,
  }) =>
      _actionExecutor.executeActions(
        actions: acts,
        pkg: widget.pkg,
        state: _state,
        appState: _appStateNotifier.value,
        route: widget.routeParams,
        form: _form,
        item: item,
        index: index,
        event: event,
        cancelToken: _cancelToken,
        onSourcesChanged: _bootPage,
        uiContext: context,
        onStateUpdated: (next) {
          if (mounted && (epoch == null || epoch == _executionEpoch)) {
            setState(() {
              _state = next;
              final fs = next['favoriteState'];
              if (fs is Map && fs['favorited'] is bool) _isFavorited = fs['favorited'] == true;
            });
          }
        },
        onAppStateUpdated: (nextApp) => _appStateNotifier.value = nextApp,
        onNavigate: (p, m) => _navigateEx(p, m, 'push', null),
        onNavigateEx: _navigateEx,
        onNavigateBack: _handleNavigateBack,
        onNavigateApp: _navigateApp,
      );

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

  void _handleNavigateBack(int delta, Map<String, dynamic>? result) {
    if (!mounted) return;
    final nav = Navigator.of(context);
    for (var i = 0; i < delta && nav.canPop(); i++) {
      nav.pop(i == 0 ? result : null);
    }
  }

  Future<void> _navigateEx(
    String targetPage,
    Map<String, dynamic> params,
    String mode,
    List<Map<String, dynamic>>? onReturn,
  ) async {
    if (!widget.pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    if (!widget.pkg.isV2Contract && mode == 'push' && onReturn == null && params.isEmpty && targetPage == widget.pkg.entryPage && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    final nav = Navigator.of(context);
    final routeBuilder = MaterialPageRoute<dynamic>(
      builder: (_) => DeepAppHostPage(
        pkg: widget.pkg,
        initialPage: targetPage,
        routeParams: params,
        customExecutor: _pipelineExecutor,
        sharedAppState: _appStateNotifier,
      ),
    );
    final res = mode == 'replace' ? await nav.pushReplacement(routeBuilder) : await nav.push(routeBuilder);
    if (!mounted) return;
    final eventPayload = {'result': res is Map ? Map<String, dynamic>.from(res) : res};
    if (onReturn != null && onReturn.isNotEmpty) await _runActions(onReturn, event: eventPayload);
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef != null && pageDef.onResume.isNotEmpty) {
      await _runActions(pageDef.onResume, event: eventPayload);
      return;
    }
    if (widget.pkg.isV2Contract || (onReturn != null && onReturn.isNotEmpty)) return;
    final patch = <String, dynamic>{};
    for (final e in const {'loadFavorites': 'favorites', 'loadHistory': 'history', 'loadTracking': 'tracking'}.entries) {
      if (!_state.containsKey(e.value) || !widget.pkg.pipelines.containsKey(e.key)) continue;
      try {
        final out = await _pipelineExecutor.execute(widget.pkg, e.key, {'state': _state, 'appState': _appStateNotifier.value, 'route': widget.routeParams, 'form': _form}, bypassCache: true);
        patch[e.value] = out.data;
      } catch (_) {}
    }
    if (mounted && patch.isNotEmpty) setState(() => _state = {..._state, ...patch});
  }

  Future<void> _syncNativeFavoriteState() async {
    final res = await DslHistoryFavoriteBridge.executeFavoritesQuery(
      widget.pkg.id,
      {'action': 'isFavorite', ...widget.routeParams},
      appName: widget.pkg.name,
    );
    if (mounted && res is Map) {
      setState(() {
        _isFavorited = res['favorited'] == true;
        if (_state.containsKey('favoriteState')) {
          _state = {..._state, 'favoriteState': Map<String, dynamic>.from(res)};
        }
      });
    }
  }

  Future<void> _toggleNativeFavorite() async {
    final detail = _state['detail'] is Map ? Map<String, dynamic>.from(_state['detail'] as Map) : const <String, dynamic>{};
    final res = await DslHistoryFavoriteBridge.executeFavoritesQuery(
      widget.pkg.id,
      {
        'action': 'toggle',
        ...widget.routeParams,
        if ('${widget.routeParams['title'] ?? ''}'.trim().isEmpty && detail['title'] != null) 'title': detail['title'],
        if ('${widget.routeParams['cover'] ?? ''}'.trim().isEmpty && detail['cover'] != null) 'cover': detail['cover'],
      },
      appName: widget.pkg.name,
    );
    if (!mounted || res is! Map) return;
    final fav = res['favorited'] == true;
    setState(() {
      _isFavorited = fav;
      if (_state.containsKey('favoriteState')) {
        _state = {..._state, 'favoriteState': Map<String, dynamic>.from(res)};
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(fav ? '已加入墨海收藏夹' : '已从收藏夹移除')),
    );
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _appStateNotifier.removeListener(_onAppStateChanged);
    if (_ownsAppState) _appStateNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null) {
      return const Scaffold(body: Center(child: Text('当前应用无可用页面')));
    }
    final hasDetailHeader = pageDef.root.children.any((n) => n.type == 'DetailHeader');
    final canAutoInfinite = _activeFeed != null && (_activeFeed!.mode == 'cursor' || _state.containsKey(_activeFeed!.paramKey));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        appBar: hasDetailHeader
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
        body: DslSourceMutationScope(
          appId: widget.pkg.id,
          onSourcesChanged: _bootPage,
          child: Stack(
            children: [
              DeepPageRenderer(
              pkg: widget.pkg,
              root: pageDef.root,
              state: _state,
              appState: _appStateNotifier.value,
              route: widget.routeParams,
              form: _form,
              loading: _loading,
              loadingMore: _loadingMore,
              hasMore: _hasMore,
              autoInfiniteScroll: canAutoInfinite,
              immersiveTopBleed: hasDetailHeader,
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
                final inferred = explicit ?? (!widget.pkg.isV2Contract ? () {
                  final f = DslActionExecutor.inferFeedFromActions(acts, state: _state);
                  return f == null ? null : DslPaginationSpec(pipeline: f.pipeline, assignTo: f.assignTo);
                }() : null);
                if (inferred != null) {
                  _activeFeed = inferred;
                  _hasMore = true;
                }
                final epoch = _executionEpoch;
                setState(() {
                  _loading = true;
                  _loadingMore = false;
                  _loadError = null;
                });
                _runActions(acts, epoch: epoch, item: item, index: index, event: event)
                    .catchError((e) {
                      if (mounted && epoch == _executionEpoch) setState(() => _loadError = '$e');
                    })
                    .whenComplete(() {
                      if (mounted && epoch == _executionEpoch) setState(() => _loading = false);
                    });
              },
            ),
            if (_loadError != null && !widget.pkg.isV2Contract)
              Positioned(
                right: 18,
                bottom: 24,
                child: Material(
                  color: Theme.of(context).cardColor.withOpacity(0.95),
                  borderRadius: BorderRadius.circular(12),
                  elevation: 3,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('加载异常', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
                        const SizedBox(width: 8),
                        TextButton(onPressed: _bootPage, child: const Text('重试')),
                      ],
                    ),
                  ),
                ),
              ),
            if (hasDetailHeader)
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
                        Text('返回片库', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
            if (hasDetailHeader)
              Positioned(
                top: MediaQuery.of(context).viewPadding.top + 14,
                right: 18,
                child: TvFocusable(
                  scaleMultiplier: 1.08,
                  borderRadius: BorderRadius.circular(999),
                  onTap: _toggleNativeFavorite,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withOpacity(0.24)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isFavorited ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          size: 15,
                          color: _isFavorited ? Colors.redAccent : Colors.white,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _isFavorited ? '已收藏' : '收藏',
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
