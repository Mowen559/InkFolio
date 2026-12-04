import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_lan_preview_handler.dart';
import '../../core/toolkits/builtin_toolkit_registry.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'deep_page_renderer.dart';
import 'dsl_shell_widgets.dart';

/// 隔离沙箱热预览页：接收 Electron 工作台热推时原地自动热更新，未点击保存前不污染正式应用库
class DslSandboxPreviewPage extends StatelessWidget {
  const DslSandboxPreviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DslLanPreviewSession?>(
      valueListenable: DslLanPreviewHandler.latestSession,
      builder: (context, session, _) {
        if (session == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('工作台真机热预览')),
            body: const Center(child: Text('等待桌面工作台推送预览载荷...')),
          );
        }

        return Stack(
          children: [
            DeepAppHostPage(
              key: ValueKey('${session.package.id}_${session.packageHash}_${session.receivedAtMs}'),
              pkg: session.package,
            ),
            Positioned(
              right: 16,
              bottom: 20,
              child: FloatingActionButton.extended(
                onPressed: () async {
                  await DslAppRepository.saveRawPackageJson(session.rawPackageJson);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已保存安装微应用：${session.package.name}')),
                    );
                  }
                },
                icon: const Icon(Icons.download_done_rounded),
                label: Text('保存安装 (${session.packageHash.isEmpty ? "预览" : session.packageHash.substring(0, 6)})'),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 首页内嵌原生微应用视口（原生支持全通顶巨幕、TV 遥控器寻焦、下拉刷新与触底自动无限滚动分页）
class DslEmbeddedPortalView extends StatefulWidget {
  final String sourceJson;
  final ScrollController? scrollController;
  final bool immersiveTopBleed;
  final VoidCallback? onOpenRuleDrawer;

  const DslEmbeddedPortalView({
    super.key,
    required this.sourceJson,
    this.scrollController,
    this.immersiveTopBleed = false,
    this.onOpenRuleDrawer,
  });

  @override
  State<DslEmbeddedPortalView> createState() => _DslEmbeddedPortalViewState();
}

class _DslEmbeddedPortalViewState extends State<DslEmbeddedPortalView> {
  late DeepAppPackage _pkg;
  late final DslIsolateExecutor _pipelineExecutor;
  late final DslActionExecutor _actionExecutor;
  late String _pageKey;
  Map<String, dynamic> _state = {};
  Map<String, dynamic> _form = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  ({String pipeline, String assignTo})? _activeFeed;
  CancelToken? _cancelToken;
  int _epoch = 0;

  String? _parseError;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor);
    _loadPackage();
    _bootInitial(fromInitState: true);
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
    _activeFeed = DslActionExecutor.inferFeedFromActions(pageDef.onLoad);

    if (pageDef.onLoad.isNotEmpty) {
      if (fromInitState) {
        _loading = true;
      } else {
        setState(() => _loading = true);
      }
      DslHostBridge.loadAppPrefs(_pkg.id).then((prefs) async {
        if (!mounted || myEpoch != _epoch) return;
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
          pkg: _pkg,
          state: _state,
          route: const {},
          form: _form,
          cancelToken: _cancelToken,
          onOpenRuleDrawer: widget.onOpenRuleDrawer,
          onSourcesChanged: _refreshSourcesAndFeed,
          onStateUpdated: (next) {
            if (mounted && myEpoch == _epoch) setState(() => _state = next);
          },
          onNavigate: _openSubPage,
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
    final pageDef = _pkg.mobilePages[_pageKey];
    if (pageDef == null || _activeFeed == null) return;
    _pipelineExecutor.evictPipelineCache(_pkg.id, _activeFeed!.pipeline);
    final resetState = {..._state, if (_state.containsKey('page')) 'page': 1};
    final myEpoch = ++_epoch;
    setState(() {
      _state = resetState;
      _hasMore = true;
      _loadingMore = false;
    });
    try {
      final out = await _pipelineExecutor.execute(
        _pkg,
        _activeFeed!.pipeline,
        {'state': resetState},
        bypassCache: true,
        cancelToken: _cancelToken,
      );
      if (!mounted || myEpoch != _epoch) return;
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
    final myEpoch = _epoch;

    setState(() => _loadingMore = true);
    try {
      final nextState = {..._state, 'page': nextPage};
      final out = await _pipelineExecutor.execute(
        _pkg,
        _activeFeed!.pipeline,
        {'state': nextState, 'route': const {}, 'form': _form},
        cancelToken: _cancelToken,
      );
      if (!mounted || myEpoch != _epoch) return;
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
      if (mounted && myEpoch == _epoch) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openSubPage(String targetPage, Map<String, dynamic> params) async {
    if (!_pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: _pkg,
          initialPage: targetPage,
          routeParams: params,
          customExecutor: _pipelineExecutor,
        ),
      ),
    );
    if (!mounted) return;
    await _refreshLocalCollectionsQuietly();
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
    final canAutoInfinite = _activeFeed != null && _state.containsKey('page');

    final renderer = DeepPageRenderer(
      pkg: _pkg,
      root: pageDef.root,
      state: _state,
      form: _form,
      loading: _loading,
      loadingMore: _loadingMore,
      hasMore: _hasMore,
      autoInfiniteScroll: canAutoInfinite,
      immersiveTopBleed: widget.immersiveTopBleed && !_pkg.isAppShell,
      scrollController: widget.scrollController,
      onRefresh: canAutoInfinite ? _handlePullToRefresh : null,
      onReachBottom: canAutoInfinite ? _handleLoadMore : null,
      onFormChanged: (f, v) => setState(() => _form = {..._form, f: v}),
      onTriggerActions: (acts, {item, index, event}) {
        final inferred = DslActionExecutor.inferFeedFromActions(acts);
        if (inferred != null) {
          _activeFeed = inferred;
          _hasMore = true;
        }
        final myEpoch = ++_epoch;
        setState(() {
          _loading = true;
          _loadingMore = false;
          _loadError = null;
        });
        _actionExecutor
            .executeActions(
              actions: acts,
              pkg: _pkg,
              state: _state,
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
              onNavigate: _openSubPage,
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

    final itemsVal = _state['items'];
    final isToolkit = _pkg.id.startsWith('toolkit-');
    final emptyAfterLoad =
        !isToolkit && !_loading && pageDef.onLoad.isNotEmpty && (itemsVal is! List || itemsVal.isEmpty);
    final showStatusPill = _loadError != null || emptyAfterLoad;

    return DslSourceMutationScope(
      appId: _pkg.id,
      onSourcesChanged: _refreshSourcesAndFeed,
      child: Stack(
        fit: StackFit.expand,
        children: [
          renderer,
        if (_pkg.isAppShell) DslShellWindowBar(onOpenRuleDrawer: widget.onOpenRuleDrawer),
        if (showStatusPill)
          Positioned(
            right: 20,
            bottom: 58,
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor.withOpacity(0.94),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _loadError != null
                            ? (_loadError!.contains('未找到数据管道')
                                ? '规则包缺少数据管道，请重新导入完整规则包（$_loadError）'
                                : '加载异常: $_loadError')
                            : '未获取到列表数据，请检查网络或重新导入规则包',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton(
                      onPressed: () => _bootInitial(bypassCache: true),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
