import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/browser/webview_scroll_support.dart';
import '../../core/kernel/bridge_namespace_registry.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/slot_registry.dart';
import '../../core/kernel/web_bundle_bridge_dispatcher.dart';
import '../../core/kernel/web_bundle_permission_store.dart';
import '../../core/kernel/web_bundle_static_server.dart';
import '../dsl/dsl_sidebar_panel_host.dart';
import '../dsl/dsl_web_embed_bridge_wiring.dart';
import 'slot_icon_view.dart';
import 'slot_web_bundle_bridge_factory.dart';

/// 插槽渲染作用域：跟踪嵌套深度（上限 `maxSlotDepth = 2`）与调用链，杜绝 A→B→A 无限套娃
class SlotRenderScope extends InheritedWidget {
  final int depth;
  final Set<String> activeChain;

  const SlotRenderScope({
    super.key,
    required this.depth,
    required this.activeChain,
    required super.child,
  });

  static SlotRenderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SlotRenderScope>();

  bool canEnter(String chainKey) =>
      depth < SlotAndExtensionRegistry.maxSlotDepth && !activeChain.contains(chainKey);

  @override
  bool updateShouldNotify(covariant SlotRenderScope oldWidget) =>
      depth != oldWidget.depth || activeChain != oldWidget.activeChain;
}

/// 四大统一载体（`action` / `dsl` / `hiker` / `webBundle`）安全隔离宿主容器
class SlotCarrierHost extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;
  final VoidCallback? onOpenHikerRule;
  final VoidCallback? onActionTriggered;
  final void Function(String eventName, Map<String, dynamic> payload)? onSlotEvent;
  final bool interactive;
  final bool pushSnapshots;
  final Widget Function(BuildContext, String)? errorBuilder;
  final Widget Function(BuildContext, List<String>, void Function(bool))? consentBuilder;
  final ValueChanged<bool>? onVisualReadyChanged;

  const SlotCarrierHost({
    super.key,
    required this.descriptor,
    this.readOnlyContext = const {},
    this.onOpenHikerRule, this.onActionTriggered, this.onSlotEvent,
    this.interactive = true, this.pushSnapshots = false,
    this.errorBuilder, this.consentBuilder, this.onVisualReadyChanged,
  });

  @override
  Widget build(BuildContext context) {
    final parent = SlotRenderScope.maybeOf(context);
    final chainKey = '${descriptor.slot}::${descriptor.providerId}';
    if (parent != null && !parent.canEnter(chainKey)) {
      debugPrint('[SlotCarrierHost] 阻止循环或超深插槽嵌套: $chainKey (depth=${parent.depth})');
      return const SizedBox.shrink();
    }
    return SlotRenderScope(
      depth: (parent?.depth ?? 0) + 1,
      activeChain: {...(parent?.activeChain ?? const <String>{}), chainKey},
      child: _buildCarrier(context),
    );
  }

  Widget _buildCarrier(BuildContext context) {
    final effectiveCarrier = (descriptor.carrier == 'action' &&
            (descriptor.entryPage?.trim().isNotEmpty ?? false))
        ? SlotCarrier.dsl
        : SlotCarrier.fromKey(descriptor.carrier);
    return switch (effectiveCarrier) {
      SlotCarrier.dsl => _DslSlotCarrierView(
          descriptor: descriptor,
          readOnlyContext: readOnlyContext,
        ),
      SlotCarrier.hiker => _HikerSlotCarrierView(
          descriptor: descriptor,
          onOpen: onOpenHikerRule,
        ),
      SlotCarrier.webBundle => _WebBundleSlotCarrierView(
          descriptor: descriptor, readOnlyContext: readOnlyContext,
          onSlotEvent: onSlotEvent, interactive: interactive, pushSnapshots: pushSnapshots,
          errorBuilder: errorBuilder, consentBuilder: consentBuilder, onVisualReadyChanged: onVisualReadyChanged,
        ),
      SlotCarrier.action => ActionChip(
          avatar: SlotIconView(
            icon: ContributionRegistry.instance.extensions.effectiveIconOf(descriptor),
            size: 16,
          ),
          label: Text(descriptor.label.isNotEmpty ? descriptor.label : descriptor.id),
          onPressed: onActionTriggered,
        ),
    };
  }
}

class _DslSlotCarrierView extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;

  const _DslSlotCarrierView({
    required this.descriptor,
    required this.readOnlyContext,
  });

  @override
  Widget build(BuildContext context) {
    final targetAppId = '${descriptor.target['appId'] ?? ''}'.trim();
    final targetEntryPage =
        (descriptor.entryPage ?? descriptor.target['entryPage']?.toString() ?? '')
            .trim();
    final normalized = (targetAppId.isNotEmpty && targetAppId != descriptor.providerId) ||
            (targetEntryPage.isNotEmpty && targetEntryPage != (descriptor.entryPage ?? ''))
        ? ContributedSlotDescriptor(
            id: descriptor.id, providerId: targetAppId.isNotEmpty ? targetAppId : descriptor.providerId,
            slot: descriptor.slot, label: descriptor.label, icon: descriptor.icon,
            when: descriptor.when, order: descriptor.order, action: descriptor.action,
            actions: descriptor.actions, component: descriptor.component,
            entryPage: targetEntryPage.isNotEmpty ? targetEntryPage : descriptor.entryPage,
            carrier: descriptor.carrier, source: descriptor.source,
            target: descriptor.target, permissions: descriptor.permissions,
          )
        : descriptor;
    return DslSidebarPanelHost(
      slot: normalized,
      initialContext: readOnlyContext,
      subscribePlayerContext: HostSlotContextHub.isPlayerDomainSlot(normalized.slot),
    );
  }
}

class _HikerSlotCarrierView extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final VoidCallback? onOpen;

  const _HikerSlotCarrierView({required this.descriptor, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: SlotIconView(
          icon: ContributionRegistry.instance.extensions.effectiveIconOf(descriptor),
          size: 20,
          color: theme.colorScheme.primary,
        ),
        title: Text(descriptor.label.isNotEmpty ? descriptor.label : descriptor.providerId),
        subtitle: const Text('已挂载海阔小程序'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onOpen,
      ),
    );
  }
}

class _WebBundleSlotCarrierView extends StatefulWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;
  final void Function(String eventName, Map<String, dynamic> payload)? onSlotEvent;
  final bool interactive;
  final bool pushSnapshots;
  final Widget Function(BuildContext, String)? errorBuilder;
  final Widget Function(BuildContext, List<String>, void Function(bool))? consentBuilder;
  final ValueChanged<bool>? onVisualReadyChanged;

  const _WebBundleSlotCarrierView({
    required this.descriptor, required this.readOnlyContext, this.onSlotEvent,
    this.interactive = true, this.pushSnapshots = false,
    this.errorBuilder, this.consentBuilder, this.onVisualReadyChanged,
  });

  @override
  State<_WebBundleSlotCarrierView> createState() => _WebBundleSlotCarrierViewState();
}

class _WebBundleSlotCarrierViewState extends State<_WebBundleSlotCarrierView> {
  String? _entryUrl;
  String? _error;
  List<String> _pendingPerms = const [];
  List<String> _effectivePerms = const [];
  bool _permsReady = false;
  InAppWebViewController? _webCtrl;
  StreamSubscription<BridgeEventEnvelope>? _bridgeEventSub;
  bool _lastVisualReady = false;
  Map<String, dynamic> _themeTokens = WebBundleBridgeDispatcher.defaultThemeTokens();

  void _reportVisualReady(bool ready) {
    if (_lastVisualReady == ready) return;
    _lastVisualReady = ready;
    final cb = widget.onVisualReadyChanged;
    if (cb == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) cb(ready); });
  }

  @override
  void initState() {
    super.initState();
    BridgeNamespaceRegistry.instance.ensureBuiltinsRegistered();
    WebBundlePermissionStore.instance.addListener(_onPermissionChanged);
    HostSlotContextHub.instance.addListener(_pushContextToWeb);
    _bridgeEventSub = BridgeEventHub.instance.stream.listen(_onBridgeEvent);
    if (widget.pushSnapshots) PlayerSlotBridge.instance.snapshotNotifier.addListener(_pushSnapshotToWeb);
    _mount();
  }

  @override
  void dispose() {
    WebBundlePermissionStore.instance.removeListener(_onPermissionChanged);
    HostSlotContextHub.instance.removeListener(_pushContextToWeb);
    _bridgeEventSub?.cancel();
    _bridgeEventSub = null;
    PlayerSlotBridge.instance.snapshotNotifier.removeListener(_pushSnapshotToWeb);
    if (_lastVisualReady) { _lastVisualReady = false; widget.onVisualReadyChanged?.call(false); }
    _webCtrl = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _WebBundleSlotCarrierView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pushSnapshots != widget.pushSnapshots) {
      final n = PlayerSlotBridge.instance.snapshotNotifier;
      if (widget.pushSnapshots) { n.addListener(_pushSnapshotToWeb); } else { n.removeListener(_pushSnapshotToWeb); }
    }
    final changed = oldWidget.descriptor.providerId != widget.descriptor.providerId ||
        oldWidget.descriptor.target['bundlePath'] != widget.descriptor.target['bundlePath'] ||
        oldWidget.descriptor.target['entryHtml'] != widget.descriptor.target['entryHtml'];
    if (changed) {
      _entryUrl = null; _error = null; _mount();
    } else if (_webCtrl != null && _encodeSafe(oldWidget.readOnlyContext) != _encodeSafe(widget.readOnlyContext)) {
      _pushContextToWeb();
    }
  }

  String _encodeSafe(Map<String, dynamic> map) {
    try { return jsonEncode(map); } catch (_) { return '{}'; }
  }

  Map<String, dynamic> _mergedContext() => {...widget.readOnlyContext, 'host': HostSlotContextHub.instance.buildHostSnapshot()};

  void _evalWebHook(String fnName, Map<String, dynamic> data) {
    final ctrl = _webCtrl;
    if (ctrl == null) return;
    final json = _encodeSafe(data).replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');
    ctrl.evaluateJavascript(source: 'window.$fnName && window.$fnName($json);');
  }

  void _pushContextToWeb() => _evalWebHook('__mohaiOnContext', _mergedContext());
  void _pushSnapshotToWeb() { if (_effectivePerms.contains('player.read')) _evalWebHook('__mohaiOnSnapshot', PlayerSlotBridge.instance.snapshotNotifier.value.toJson()); }

  void _onBridgeEvent(BridgeEventEnvelope ev) {
    final ctrl = _webCtrl;
    if (ctrl == null) return;
    if (ev.requiredPermission != null && !_effectivePerms.contains(ev.requiredPermission)) return;
    if (ev.legacyGlobalHook != null) _evalWebHook(ev.legacyGlobalHook!, ev.payload);
    final payloadJson = _encodeSafe(ev.payload).replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');
    final nameJson = jsonEncode(ev.eventName);
    ctrl.evaluateJavascript(source: 'window.__mohaiOnEvent && window.__mohaiOnEvent($nameJson, $payloadJson);');
  }

  void _onPermissionChanged() {
    if (!mounted) return;
    final pid = widget.descriptor.providerId;
    final declared = widget.descriptor.permissions;
    final pending = WebBundlePermissionStore.instance.pendingSensitivePermissions(pid, declared);
    final effective = WebBundlePermissionStore.instance.effectivePermissions(pid, declared);
    final needStart = !_permsReady && pending.isEmpty && _entryUrl == null;
    setState(() {
      _effectivePerms = effective;
      _pendingPerms = pending;
      if (pending.isNotEmpty) {
        _permsReady = false;
        _entryUrl = null;
      } else if (needStart) {
        _permsReady = true;
      }
    });
    if (needStart) _startStaticServer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    _themeTokens = {
      'isDark': isDark,
      'brightness': isDark ? 'dark' : 'light',
      'primary': WebBundleBridgeDispatcher.hexColor(scheme.primary),
      'background': WebBundleBridgeDispatcher.hexColor(scheme.surface),
      'surface': WebBundleBridgeDispatcher.hexColor(scheme.surfaceContainerLow),
      'onSurface': WebBundleBridgeDispatcher.hexColor(scheme.onSurface),
      'border': WebBundleBridgeDispatcher.hexColor(scheme.outlineVariant),
    };
  }

  Future<void> _mount() async {
    await WebBundlePermissionStore.instance.ensureLoaded();
    final pid = widget.descriptor.providerId;
    final declared = widget.descriptor.permissions;
    final pending = WebBundlePermissionStore.instance.pendingSensitivePermissions(pid, declared);
    final effective = WebBundlePermissionStore.instance.effectivePermissions(pid, declared);
    if (!mounted) return;
    if (pending.isNotEmpty) {
      setState(() {
        _pendingPerms = pending;
        _effectivePerms = effective;
        _permsReady = false;
      });
      return;
    }
    setState(() {
      _pendingPerms = const [];
      _effectivePerms = effective;
      _permsReady = true;
    });
    await _startStaticServer();
  }

  Future<void> _decidePermissions({required bool allow}) async {
    final pid = widget.descriptor.providerId;
    await WebBundlePermissionStore.instance.recordDecision(
      providerId: pid,
      granted: allow ? _pendingPerms : const [],
      denied: allow ? const [] : _pendingPerms,
    );
    if (!mounted) return;
    setState(() {
      _effectivePerms = WebBundlePermissionStore.instance.effectivePermissions(pid, widget.descriptor.permissions);
      _pendingPerms = const [];
      _permsReady = true;
    });
    await _startStaticServer();
  }

  Future<void> _startStaticServer() async {
    final bundlePath = '${widget.descriptor.target['bundlePath'] ?? ''}'.trim();
    final entryHtml = '${widget.descriptor.target['entryHtml'] ?? 'index.html'}'.trim();
    if (bundlePath.isEmpty) {
      setState(() => _error = '缺少 webBundle 目录路径');
      return;
    }
    final rootDir = Directory(bundlePath);
    if (!await rootDir.exists()) {
      if (!mounted) return;
      _reportVisualReady(false);
      setState(() => _error = '扩展包目录不存在（可能已被移动或删除），请重新导入或切回默认背景');
      return;
    }
    try {
      final url = await WebBundleStaticServer.instance.mountBundle(
        rootDir: rootDir,
        entryHtml: entryHtml,
      );
      if (!mounted) return;
      setState(() { _entryUrl = url; _error = null; });
      _reportVisualReady(true);
    } catch (e) {
      if (!mounted) return;
      _reportVisualReady(false);
      setState(() => _error = '静态包挂载失败: $e');
    }
  }

  WebBundleBridgeDispatcher _buildDispatcher() => SlotWebBundleBridgeFactory.build(
        providerId: widget.descriptor.providerId,
        permissionsProvider: () => _effectivePerms,
        readOnlyContextProvider: _mergedContext,
        themeTokensProvider: () => _themeTokens,
        isMounted: () => mounted,
        contextProvider: () => context,
        slotEventChannelProvider: () => widget.readOnlyContext['__slotEventChannel']?.toString(),
        onSlotEvent: widget.onSlotEvent,
      );

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      _reportVisualReady(false);
      return widget.errorBuilder?.call(context, _error!) ??
          Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)));
    }
    if (!_permsReady && _pendingPerms.isNotEmpty) {
      _reportVisualReady(false);
      if (widget.consentBuilder != null) {
        return widget.consentBuilder!(context, _pendingPerms, (allow) => _decidePermissions(allow: allow));
      }
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('前端扩展请求敏感权限', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text('「${widget.descriptor.label.isNotEmpty ? widget.descriptor.label : widget.descriptor.providerId}」申请：', style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                for (final p in _pendingPerms)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text('• ${WebBundlePermissionStore.labelOf(p)} ($p)', style: theme.textTheme.bodySmall),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(onPressed: () => _decidePermissions(allow: true), child: const Text('允许并加载')),
                    OutlinedButton(onPressed: () => _decidePermissions(allow: false), child: const Text('仅基础权限')),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    final url = _entryUrl;
    if (url == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2));

    final dispatcher = _buildDispatcher();
    final allowedUri = Uri.tryParse(url);
    final webView = InAppWebView(
      key: ValueKey('web_bundle_${widget.descriptor.providerId}_$url'),
      gestureRecognizers: widget.interactive
          ? WebviewScrollSupport.buildGestureRecognizers(isCompactCard: false)
          : const {},
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        useShouldOverrideUrlLoading: true,
        useHybridComposition: DslWebEmbedBridgeWiring.shouldUseHybridComposition(),
        useShouldInterceptRequest: false,
        useOnLoadResource: false,
      ),
      shouldOverrideUrlLoading: (_, action) async {
        final target = action.request.url;
        if (target == null) return NavigationActionPolicy.ALLOW;
        final scheme = target.scheme.toLowerCase();
        if (scheme == 'about') return NavigationActionPolicy.ALLOW;
        if (scheme != 'http' && scheme != 'https') return NavigationActionPolicy.CANCEL;
        if (allowedUri == null) return NavigationActionPolicy.CANCEL;
        final sameOrigin = scheme == allowedUri.scheme &&
            target.host == allowedUri.host &&
            target.port == allowedUri.port;
        final allowedPrefix = allowedUri.pathSegments.take(2).join('/');
        final targetPrefix = target.pathSegments.take(2).join('/');
        final sameBundle = sameOrigin && allowedPrefix.isNotEmpty && targetPrefix == allowedPrefix;
        return sameBundle ? NavigationActionPolicy.ALLOW : NavigationActionPolicy.CANCEL;
      },
      onWebViewCreated: (controller) {
        _webCtrl = controller;
        controller.addJavaScriptHandler(
          handlerName: 'mohaiBridge',
          callback: dispatcher.handleRawArgs,
        );
      },
      onLoadStop: (_, __) {
        _pushContextToWeb();
        for (final ev in BridgeNamespaceRegistry.instance.buildInitialEvents(_effectivePerms)) {
          _onBridgeEvent(ev);
        }
        if (widget.pushSnapshots) _pushSnapshotToWeb();
      },
    );
    if (!widget.interactive) {
      return IgnorePointer(child: ExcludeFocus(child: webView));
    }
    return webView;
  }
}
