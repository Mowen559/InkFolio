import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_lan_preview_handler.dart';
import '../../domain/dsl/deep_page_models.dart';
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

  @override
  void initState() {
    super.initState();
    final map = jsonDecode(widget.sourceJson) as Map<String, dynamic>;
    _pkg = DeepAppPackage.fromJson(map);
    _pipelineExecutor = DslIsolateExecutor();
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor);
    final pages = _pkg.mobilePages;
    _pageKey = pages.containsKey(_pkg.entryPage) ? _pkg.entryPage : pages.keys.first;
    _bootInitial();
  }

  @override
  void didUpdateWidget(covariant DslEmbeddedPortalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceJson != widget.sourceJson) {
      final map = jsonDecode(widget.sourceJson) as Map<String, dynamic>;
      _pkg = DeepAppPackage.fromJson(map);
      final pages = _pkg.mobilePages;
      _pageKey = pages.containsKey(_pkg.entryPage) ? _pkg.entryPage : pages.keys.first;
      _form = {};
      _bootInitial(bypassCache: true);
    }
  }

  void _bootInitial({bool bypassCache = false}) {
    final pageDef = _pkg.mobilePages[_pageKey];
    if (pageDef == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    final myEpoch = ++_epoch;
    if (bypassCache) _pipelineExecutor.evictPipelineCache(_pkg.id);

    _state = Map<String, dynamic>.from(pageDef.state);
    _hasMore = true;
    _loadingMore = false;
    _activeFeed = DslActionExecutor.inferFeedFromActions(pageDef.onLoad);

    if (pageDef.onLoad.isNotEmpty) {
      setState(() => _loading = true);
      DslHostBridge.loadAppPrefs(_pkg.id).then((prefs) async {
        if (!mounted || myEpoch != _epoch) return;
        final savedUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
        if (savedUrl.isNotEmpty && '${_state['apiBaseUrl'] ?? ''}'.isEmpty) {
          _state = {..._state, 'apiBaseUrl': savedUrl, 'prefs': prefs};
        }
        await _actionExecutor.executeActions(
          actions: pageDef.onLoad,
          pkg: _pkg,
          state: _state,
          route: const {},
          form: _form,
          cancelToken: _cancelToken,
          onOpenRuleDrawer: widget.onOpenRuleDrawer,
          onStateUpdated: (next) {
            if (mounted && myEpoch == _epoch) setState(() => _state = next);
          },
          onNavigate: _openSubPage,
        );
      }).catchError((_) {}).whenComplete(() {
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

  void _openSubPage(String targetPage, Map<String, dynamic> params) {
    if (!_pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: _pkg,
          initialPage: targetPage,
          routeParams: params,
          customExecutor: _pipelineExecutor,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              onStateUpdated: (next) {
                if (mounted && myEpoch == _epoch) setState(() => _state = next);
              },
              onNavigate: _openSubPage,
            )
            .catchError((_) {})
            .whenComplete(() {
              if (mounted && myEpoch == _epoch) setState(() => _loading = false);
            });
      },
    );

    if (!_pkg.isAppShell) return renderer;
    return Stack(
      fit: StackFit.expand,
      children: [
        renderer,
        DslShellWindowBar(onOpenRuleDrawer: widget.onOpenRuleDrawer),
      ],
    );
  }
}
