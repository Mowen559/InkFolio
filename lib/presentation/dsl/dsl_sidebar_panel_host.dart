import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/together/together_room_service.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'deep_page_renderer.dart';
import '../toolkits/dsl_source_card_actions.dart';

/// 微内核 `sidebar.panel` 插槽宿主：在侧边栏第二栏中无内置业务地托管外部 DeepPage DSL 面板。
class DslSidebarPanelHost extends StatefulWidget {
  @visibleForTesting
  static Future<DeepAppPackage?> Function(String appId)? testAppResolver;

  final ContributedSlotDescriptor slot;
  final Map<String, dynamic> initialContext;
  final bool subscribePlayerContext;
  final Future<DeepAppPackage?> Function(String appId)? appResolver;
  final DslIsolateExecutor? customExecutor;
  final VoidCallback? onCloseSidebar;

  const DslSidebarPanelHost({
    super.key,
    required this.slot,
    this.initialContext = const {},
    this.subscribePlayerContext = false,
    this.appResolver,
    this.customExecutor,
    this.onCloseSidebar,
  });

  @override
  State<DslSidebarPanelHost> createState() => _DslSidebarPanelHostState();
}

class _DslSidebarPanelHostState extends State<DslSidebarPanelHost> {
  late final DslIsolateExecutor _pipelineExecutor;
  late final DslActionExecutor _actionExecutor;
  DeepAppPackage? _pkg;
  String _pageKey = 'home';
  Map<String, dynamic> _state = const {};
  Map<String, dynamic> _appState = const {};
  Map<String, dynamic> _form = const {};
  Map<String, dynamic> _routeContext = const {};
  String _lastMediaIdentity = '';
  String _lastContextSig = '';
  CancelToken? _cancelToken;
  bool _loading = true;
  String? _loadError;
  int _loadEpoch = 0;
  bool _playerSubAttached = false;

  @override
  void initState() {
    super.initState();
    _pipelineExecutor = widget.customExecutor ??
        DslIsolateExecutor(
          appResolver: widget.appResolver ??
              DslSidebarPanelHost.testAppResolver ??
              DslAppRepository.resolveAppById,
          capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
        );
    _actionExecutor = DslActionExecutor(pipelineExecutor: _pipelineExecutor);
    _routeContext = _buildRouteContext();
    _lastContextSig = _encodeContextSig(widget.initialContext);
    _lastMediaIdentity = PlayerSlotBridge.instance.snapshotNotifier.value.mediaIdentityKey;
    HostSlotContextHub.instance.addListener(_onHostContextChanged);
    _syncPlayerSubscription();
    TogetherRoomService.instance.addListener(_onTogetherChanged);
    _loadPackage();
  }

  void _syncPlayerSubscription() {
    if (widget.subscribePlayerContext && !_playerSubAttached) {
      PlayerSlotBridge.instance.snapshotNotifier.addListener(_onPlayerSnapshotChanged);
      _playerSubAttached = true;
    } else if (!widget.subscribePlayerContext && _playerSubAttached) {
      PlayerSlotBridge.instance.snapshotNotifier.removeListener(_onPlayerSnapshotChanged);
      _playerSubAttached = false;
    }
  }

  String _encodeContextSig(Map<String, dynamic> ctx) {
    try {
      final filtered = Map<String, dynamic>.from(ctx)..remove('host');
      return jsonEncode(filtered);
    } catch (_) {
      return '${ctx.hashCode}';
    }
  }

  Map<String, dynamic> _buildRouteContext() {
    final hostSnap = HostSlotContextHub.instance.buildHostSnapshot();
    final playerMap = widget.subscribePlayerContext
        ? PlayerSlotBridge.instance.snapshotNotifier.value.toJson()
        : const <String, dynamic>{};
    final merged = <String, dynamic>{
      ...widget.initialContext,
      ...playerMap,
      'host': hostSnap,
    };
    return <String, dynamic>{
      ...merged,
      'slotData': Map<String, dynamic>.unmodifiable(widget.initialContext),
      'hostContext': Map<String, dynamic>.unmodifiable(merged),
    };
  }

  void _onHostContextChanged() {
    if (!mounted) return;
    setState(() => _routeContext = _buildRouteContext());
  }

  void _onPlayerSnapshotChanged() {
    if (!mounted || !widget.subscribePlayerContext) return;
    final nextSnap = PlayerSlotBridge.instance.snapshotNotifier.value;
    if (nextSnap.mediaIdentityKey == _lastMediaIdentity) return;
    _lastMediaIdentity = nextSnap.mediaIdentityKey;
    setState(() => _routeContext = _buildRouteContext());
    final pkg = _pkg;
    final pageDef = pkg?.mobilePages[_pageKey];
    if (pkg != null && pageDef != null && pageDef.onLoad.isNotEmpty) {
      _runActions(pageDef.onLoad, epoch: _loadEpoch);
    }
  }

  @override
  void didUpdateWidget(covariant DslSidebarPanelHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subscribePlayerContext != widget.subscribePlayerContext) {
      _syncPlayerSubscription();
    }
    if (oldWidget.slot.uniqueKey != widget.slot.uniqueKey ||
        oldWidget.slot.entryPage != widget.slot.entryPage) {
      _lastContextSig = _encodeContextSig(widget.initialContext);
      _routeContext = _buildRouteContext();
      _loadPackage();
      return;
    }
    final nextSig = _encodeContextSig(widget.initialContext);
    if (nextSig != _lastContextSig) {
      _lastContextSig = nextSig;
      setState(() => _routeContext = _buildRouteContext());
      final pkg = _pkg;
      if (pkg == null) return;
      final epoch = ++_loadEpoch;
      _cancelToken?.cancel();
      _cancelToken = CancelToken();
      final pageDef = pkg.mobilePages[_pageKey];
      if (pageDef != null && pageDef.onLoad.isNotEmpty) {
        _runActions(pageDef.onLoad, epoch: epoch).whenComplete(() {
          if (mounted && epoch == _loadEpoch && _loading) {
            setState(() => _loading = false);
          }
        });
      } else if (_loading) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    HostSlotContextHub.instance.removeListener(_onHostContextChanged);
    if (_playerSubAttached) {
      PlayerSlotBridge.instance.snapshotNotifier.removeListener(_onPlayerSnapshotChanged);
      _playerSubAttached = false;
    }
    TogetherRoomService.instance.removeListener(_onTogetherChanged);
    super.dispose();
  }

  void _onTogetherChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _loadPackage() async {
    final epoch = ++_loadEpoch;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final resolver =
          widget.appResolver ?? DslSidebarPanelHost.testAppResolver ?? DslAppRepository.resolveAppById;
      final pkg = await resolver(widget.slot.providerId);
      if (!mounted || epoch != _loadEpoch) return;
      if (pkg == null) {
        setState(() {
          _pkg = null;
          _loading = false;
          _loadError = '未找到规则应用：${widget.slot.providerId}';
        });
        return;
      }
      final preferred = widget.slot.entryPage?.trim() ??
          widget.slot.action?['page']?.toString().trim() ??
          '';
      final pageKey = (preferred.isNotEmpty && pkg.mobilePages.containsKey(preferred))
          ? preferred
          : pkg.entryPage;
      final pageDef = pkg.mobilePages[pageKey];
      setState(() {
        _pkg = pkg;
        _pageKey = pageKey;
        _state = Map<String, dynamic>.from(pageDef?.state ?? const {});
        _appState = Map<String, dynamic>.from(pkg.appState);
        _form = const {};
        _loading = pageDef != null && pageDef.onLoad.isNotEmpty;
      });
      if (pageDef != null && pageDef.onLoad.isNotEmpty) {
        await _runActions(pageDef.onLoad, epoch: epoch);
      }
      if (mounted && epoch == _loadEpoch) {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted && epoch == _loadEpoch) {
        setState(() {
          _loading = false;
          _loadError = '$e';
        });
      }
    }
  }

  Future<void> _runActions(
    List<Map<String, dynamic>> acts, {
    int? epoch,
    Map<String, dynamic>? item,
    int? index,
    Map<String, dynamic>? event,
  }) async {
    final pkg = _pkg;
    if (pkg == null) return;
    await _actionExecutor.executeActions(
      actions: acts,
      pkg: pkg,
      state: _state,
      appState: _appState,
      route: _routeContext,
      form: _form,
      item: item,
      index: index,
      event: event,
      cancelToken: _cancelToken,
      uiContext: context,
      onSourcesChanged: _loadPackage,
      onStateUpdated: (next) {
        if (mounted && (epoch == null || epoch == _loadEpoch)) {
          setState(() => _state = next);
        }
      },
      onAppStateUpdated: (nextApp) {
        if (mounted) setState(() => _appState = nextApp);
      },
      onNavigate: (page, params) {
        if (!mounted) return;
        SafeNavigator.pushUnique(
          context,
          MaterialPageRoute(
            settings: const RouteSettings(name: '/deep_app'),
            builder: (_) => DeepAppHostPage(
              pkg: pkg,
              initialPage: page,
              routeParams: params,
            ),
          ),
          dedupeKey: SafeNavigator.deepAppRouteKey(pkg.id, page, params),
        );
      },
      onNavigateBack: (_, __) => Navigator.of(context).maybePop(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_pkg == null && _loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_pkg == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.extension_off_outlined, size: 36, color: theme.hintColor),
              const SizedBox(height: 10),
              Text(_loadError ?? '侧栏面板加载失败', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: _loadPackage, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final pkg = _pkg!;
    final pageDef = pkg.mobilePages[_pageKey];
    if (pageDef == null) {
      return Center(child: Text('未找到页面：$_pageKey'));
    }
    return DslSourceMutationScope(
      appId: pkg.id,
      onSourcesChanged: _loadPackage,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: DeepPageRenderer(
        pkg: pkg,
        root: pageDef.root,
        state: _state,
        appState: _appState,
        route: _routeContext,
        form: _form,
        loading: _loading,
        onFormChanged: (f, v) => setState(() => _form = {..._form, f: v}),
        onQueryPipeline: (pipeline, {extraState}) async {
          final out = await _pipelineExecutor.execute(
            pkg,
            pipeline,
            {
              'state': {..._state, ...?extraState},
              'appState': _appState,
              'route': _routeContext,
              'params': _routeContext,
              'form': _form,
              'room': TogetherRoomService.instance.toSnapshotMap(),
            },
            cancelToken: _cancelToken,
          );
          return out.data;
        },
        onTriggerActions: (acts, {item, index, event}) {
          final epoch = _loadEpoch;
          _runActions(acts, epoch: epoch, item: item, index: index, event: event);
        },
          ),
        ),
      ),
    );
  }
}
