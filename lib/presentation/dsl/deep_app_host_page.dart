import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../core/dsl/dsl_history_favorite_bridge.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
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

  const DeepAppHostPage({
    super.key,
    required this.pkg,
    this.initialPage,
    this.routeParams = const {},
    this.customExecutor,
  });

  @override
  State<DeepAppHostPage> createState() => _DeepAppHostPageState();
}

class _DeepAppHostPageState extends State<DeepAppHostPage> {
  late final DslIsolateExecutor _pipelineExecutor;
  late final DslActionExecutor _actionExecutor;
  late String _pageKey;
  Map<String, dynamic> _state = {};
  Map<String, dynamic> _form = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _isFavorited = false;
  ({String pipeline, String assignTo})? _activeFeed;
  CancelToken? _cancelToken;
  int _executionEpoch = 0;

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = widget.customExecutor ?? DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor);
    final pages = widget.pkg.mobilePages;
    _pageKey = (widget.initialPage != null && pages.containsKey(widget.initialPage))
        ? widget.initialPage!
        : (pages.containsKey(widget.pkg.entryPage) ? widget.pkg.entryPage : pages.keys.first);
    _bootPage();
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
    _activeFeed = DslActionExecutor.inferFeedFromActions(pageDef.onLoad, state: _state);
    if (pageDef.root.children.any((n) => n.type == 'DetailHeader')) {
      _syncNativeFavoriteState();
    }

    if (pageDef.onLoad.isNotEmpty) {
      _loading = true;
      DslHostBridge.loadAppPrefs(widget.pkg.id).then((prefs) async {
        if (!mounted || epoch != _executionEpoch) return;
        final savedUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
        final savedSourceId = '${prefs['activeSourceId'] ?? ''}'.trim();
        final savedCat = '${prefs['category'] ?? prefs['activeCategory'] ?? ''}'.trim();
        final curSourceId = '${_state['activeSourceId'] ?? ''}'.trim();
        final curCat = '${_state['category'] ?? ''}'.trim();
        _state = {
          ..._state,
          'prefs': prefs,
          if (savedUrl.isNotEmpty && '${_state['apiBaseUrl'] ?? ''}'.isEmpty) 'apiBaseUrl': savedUrl,
          if (savedSourceId.isNotEmpty && (curSourceId.isEmpty || curSourceId == 'auto')) 'activeSourceId': savedSourceId,
          if (savedCat.isNotEmpty && curCat.isEmpty) 'category': savedCat,
        };
        await _actionExecutor.executeActions(
          actions: pageDef.onLoad,
          pkg: widget.pkg,
          state: _state,
          route: widget.routeParams,
          form: _form,
          cancelToken: _cancelToken,
          onSourcesChanged: _bootPage,
          onStateUpdated: (next) {
            if (mounted && epoch == _executionEpoch) {
              setState(() {
                _state = next;
                final fs = next['favoriteState'];
                if (fs is Map && fs['favorited'] is bool) _isFavorited = fs['favorited'] == true;
              });
            }
          },
          onNavigate: _navigate,
          onNavigateApp: _navigateApp,
        );
      }).catchError((_) {}).whenComplete(() {
      if (mounted && epoch == _executionEpoch) setState(() => _loading = false);
      });
    }
  }

  Future<void> _handlePullToRefresh() async {
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null || _activeFeed == null) return;
    _pipelineExecutor.evictPipelineCache(widget.pkg.id, _activeFeed!.pipeline);
    final resetState = {..._state, if (_state.containsKey('page')) 'page': 1};
    final epoch = ++_executionEpoch;
    setState(() {
      _state = resetState;
      _hasMore = true;
      _loadingMore = false;
    });
    try {
      final out = await _pipelineExecutor.execute(
        widget.pkg,
        _activeFeed!.pipeline,
        {'state': resetState, 'route': widget.routeParams, 'form': _form},
        bypassCache: true,
        cancelToken: _cancelToken,
      );
      if (!mounted || epoch != _executionEpoch) return;
      setState(() {
        _state = DslActionExecutor.writeStatePath(resetState, _activeFeed!.assignTo, out.data);
      });
    } catch (_) {}
  }

  Future<void> _handleLoadMore() async {
    if (_loading || _loadingMore || !_hasMore || _activeFeed == null || !_state.containsKey('page')) return;
    final curPage = int.tryParse('${_state['page'] ?? 1}') ?? 1;
    final nextPage = curPage + 1;
    final cleanKey = _activeFeed!.assignTo.replaceFirst(RegExp(r'^state\.'), '');
    final epoch = _executionEpoch;

    setState(() => _loadingMore = true);
    try {
      final nextState = {..._state, 'page': nextPage};
      final out = await _pipelineExecutor.execute(
        widget.pkg,
        _activeFeed!.pipeline,
        {'state': nextState, 'route': widget.routeParams, 'form': _form},
        bypassCache: true,
        cancelToken: _cancelToken,
      );
      if (!mounted || epoch != _executionEpoch) return;
      final incoming = out.data is List ? (out.data as List) : const [];
      if (incoming.isEmpty) {
        setState(() => _hasMore = false);
        return;
      }
      final prevList = _state[cleanKey] is List ? (_state[cleanKey] as List) : const [];
      final merged = DslActionExecutor.mergeUniqueRecords(prevList, incoming);
      setState(() {
        _state = {..._state, 'page': nextPage, cleanKey: merged};
        if (merged.length == prevList.length) _hasMore = false;
      });
    } catch (_) {
      // 单次网络抖动静默容错，下次触底可继续重试
    } finally {
      if (mounted && epoch == _executionEpoch) setState(() => _loadingMore = false);
    }
  }

  void _navigate(String targetPage, Map<String, dynamic> params) {
    if (!widget.pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    if (targetPage == widget.pkg.entryPage && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context)
        .push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: widget.pkg,
          initialPage: targetPage,
          routeParams: params,
          customExecutor: _pipelineExecutor,
        ),
      ),
    )
        .then((_) async {
      if (!mounted) return;
      final patch = <String, dynamic>{};
      for (final e in const {'loadFavorites': 'favorites', 'loadHistory': 'history', 'loadTracking': 'tracking'}.entries) {
        if (!_state.containsKey(e.value) || !widget.pkg.pipelines.containsKey(e.key)) continue;
        try {
          final out = await _pipelineExecutor.execute(
            widget.pkg,
            e.key,
            {'state': _state, 'route': widget.routeParams, 'form': _form},
            bypassCache: true,
          );
          patch[e.value] = out.data;
        } catch (_) {}
      }
      if (mounted && patch.isNotEmpty) setState(() => _state = {..._state, ...patch});
    });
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef == null) {
      return const Scaffold(body: Center(child: Text('当前应用无可用页面')));
    }
    final hasDetailHeader = pageDef.root.children.any((n) => n.type == 'DetailHeader');
    final canAutoInfinite = _activeFeed != null && _state.containsKey('page');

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
              onTriggerActions: (acts, {item, index, event}) {
                final inferred = DslActionExecutor.inferFeedFromActions(acts, state: _state);
                if (inferred != null) {
                  _activeFeed = inferred;
                  _hasMore = true;
                }
                final epoch = _executionEpoch;
                setState(() {
                  _loading = true;
                  _loadingMore = false;
                });
                _actionExecutor
                    .executeActions(
                      actions: acts,
                      pkg: widget.pkg,
                      state: _state,
                      route: widget.routeParams,
                      form: _form,
                      item: item,
                      index: index,
                      event: event,
                      cancelToken: _cancelToken,
                      onSourcesChanged: _bootPage,
                      uiContext: context,
                      onStateUpdated: (next) {
                        if (mounted && epoch == _executionEpoch) {
                          setState(() {
                            _state = next;
                            final fs = next['favoriteState'];
                            if (fs is Map && fs['favorited'] is bool) _isFavorited = fs['favorited'] == true;
                          });
                        }
                      },
                      onNavigate: _navigate,
                      onNavigateApp: _navigateApp,
                    )
                    .catchError((_) {})
                    .whenComplete(() {
                      if (mounted && epoch == _executionEpoch) setState(() => _loading = false);
                    });
              },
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
