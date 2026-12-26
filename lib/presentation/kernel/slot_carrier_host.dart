import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/agent/agent_models.dart';
import '../../core/agent/app_command_bus.dart';
import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_role_dispatcher.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/slot_registry.dart';
import '../../core/kernel/web_bundle_bridge_dispatcher.dart';
import '../../core/kernel/web_bundle_permission_store.dart';
import '../../core/kernel/web_bundle_static_server.dart';
import '../dsl/dsl_sidebar_panel_host.dart';
import 'kernel_slot_bar.dart';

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
  final bool interactive;
  final bool pushSnapshots;

  const SlotCarrierHost({
    super.key,
    required this.descriptor,
    this.readOnlyContext = const {},
    this.onOpenHikerRule,
    this.onActionTriggered,
    this.interactive = true,
    this.pushSnapshots = false,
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
          descriptor: descriptor,
          readOnlyContext: readOnlyContext,
          interactive: interactive,
          pushSnapshots: pushSnapshots,
        ),
      SlotCarrier.action => ActionChip(
          avatar: Icon(KernelSlotBar.resolveSlotIcon(descriptor.icon), size: 16),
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
            id: descriptor.id,
            providerId: targetAppId.isNotEmpty ? targetAppId : descriptor.providerId,
            slot: descriptor.slot,
            label: descriptor.label,
            icon: descriptor.icon,
            when: descriptor.when,
            order: descriptor.order,
            action: descriptor.action,
            actions: descriptor.actions,
            component: descriptor.component,
            entryPage: targetEntryPage.isNotEmpty ? targetEntryPage : descriptor.entryPage,
            carrier: descriptor.carrier,
            source: descriptor.source,
            target: descriptor.target,
            permissions: descriptor.permissions,
          )
        : descriptor;
    return DslSidebarPanelHost(
      slot: normalized,
      initialContext: readOnlyContext,
      subscribePlayerContext: normalized.slot.startsWith('player.'),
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
        leading: Icon(KernelSlotBar.resolveSlotIcon(descriptor.icon), color: theme.colorScheme.primary),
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
  final bool interactive;
  final bool pushSnapshots;

  const _WebBundleSlotCarrierView({
    required this.descriptor,
    required this.readOnlyContext,
    this.interactive = true,
    this.pushSnapshots = false,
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
  Map<String, dynamic> _themeTokens = WebBundleBridgeDispatcher.defaultThemeTokens();

  @override
  void initState() {
    super.initState();
    WebBundlePermissionStore.instance.addListener(_onPermissionChanged);
    if (widget.pushSnapshots) {
      PlayerSlotBridge.instance.snapshotNotifier.addListener(_pushSnapshotToWeb);
    }
    _mount();
  }

  @override
  void dispose() {
    WebBundlePermissionStore.instance.removeListener(_onPermissionChanged);
    PlayerSlotBridge.instance.snapshotNotifier.removeListener(_pushSnapshotToWeb);
    _webCtrl = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _WebBundleSlotCarrierView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pushSnapshots != widget.pushSnapshots) {
      if (widget.pushSnapshots) {
        PlayerSlotBridge.instance.snapshotNotifier.addListener(_pushSnapshotToWeb);
      } else {
        PlayerSlotBridge.instance.snapshotNotifier.removeListener(_pushSnapshotToWeb);
      }
    }
    final changed = oldWidget.descriptor.providerId != widget.descriptor.providerId ||
        oldWidget.descriptor.target['bundlePath'] != widget.descriptor.target['bundlePath'] ||
        oldWidget.descriptor.target['entryHtml'] != widget.descriptor.target['entryHtml'];
    if (changed) {
      _entryUrl = null;
      _error = null;
      _mount();
    }
  }

  void _pushSnapshotToWeb() {
    final ctrl = _webCtrl;
    if (ctrl == null || !_effectivePerms.contains('player.read')) return;
    final json = jsonEncode(PlayerSlotBridge.instance.snapshotNotifier.value.toJson())
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    ctrl.evaluateJavascript(source: 'window.__mohaiOnSnapshot && window.__mohaiOnSnapshot($json);');
  }

  void _onPermissionChanged() {
    if (!mounted) return;
    final pid = widget.descriptor.providerId;
    final declared = widget.descriptor.permissions;
    setState(() {
      _effectivePerms = WebBundlePermissionStore.instance.effectivePermissions(pid, declared);
    });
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
    try {
      final url = await WebBundleStaticServer.instance.mountBundle(
        rootDir: Directory(bundlePath),
        entryHtml: entryHtml,
      );
      if (!mounted) return;
      setState(() {
        _entryUrl = url;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '静态包挂载失败: $e');
    }
  }

  WebBundleBridgeDispatcher _buildDispatcher() {
    return WebBundleBridgeDispatcher(
      providerId: widget.descriptor.providerId,
      permissions: _effectivePerms,
      permissionsProvider: () => _effectivePerms,
      readOnlyContextProvider: () => widget.readOnlyContext,
      playerSnapshotProvider: () => PlayerSlotBridge.instance.snapshotNotifier.value.toJson(),
      themeTokensProvider: () => _themeTokens,
      storageGet: AppDatabase.instance.getVar,
      storageSet: AppDatabase.instance.putVar,
      storageRemove: AppDatabase.instance.clearVar,
      playerCommand: (command, payload) => PlayerSlotBridge.instance.dispatchCommand(
        command: command,
        grantedPermissions: _effectivePerms,
        payload: payload,
      ),
      frameCapturer: ({format = 'image/jpeg', timeoutMs = 3000, maxWidth, quality = 80}) =>
          PlayerSlotBridge.instance.captureFrame(
        grantedPermissions: _effectivePerms,
        format: format,
        timeoutMs: timeoutMs,
        maxWidth: maxWidth,
        quality: quality,
      ),
      capabilitiesProvider: () =>
          PlayerSlotBridge.instance.getCapabilities(grantedPermissions: _effectivePerms),
      configApplier: (patch) =>
          PlayerSlotBridge.instance.configure(grantedPermissions: _effectivePerms, patch: patch),
      roleInvoker: ({
        required role,
        required pipeline,
        required params,
        required mode,
        required protocol,
      }) =>
          DslRoleDispatcher.executeCallRole(
        {
          'op': 'callRole',
          'role': role,
          'pipeline': pipeline,
          'params': params,
          'mode': mode,
          if (protocol.isNotEmpty) 'protocol': protocol,
        },
        DslIsolateExecutor(),
        hostAppId: widget.descriptor.providerId,
        appResolver: DslAppRepository.resolveAppById,
        cancelToken: CancelToken(),
        bypassCache: true,
      ),
      navigatorInvoker: (tool, args) async {
        final res = await AppCommandBus.instance.dispatch(
          AgentInvocation(tool: tool, args: args, channelMode: AgentChannelMode.direct),
        );
        return (ok: res.isOk, message: res.message ?? (res.isOk ? 'ok' : (res.errorCode ?? 'error')), data: res.data);
      },
      openUrl: (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
      showToast: (msg) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
      );
    }
    if (!_permsReady && _pendingPerms.isNotEmpty) {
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
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: true,
        useShouldOverrideUrlLoading: true,
      ),
      shouldOverrideUrlLoading: (_, action) async {
        final target = action.request.url;
        if (target == null) return NavigationActionPolicy.ALLOW;
        final scheme = target.scheme.toLowerCase();
        if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
          return NavigationActionPolicy.ALLOW;
        }
        final sameOrigin = allowedUri != null &&
            scheme == allowedUri.scheme &&
            target.host == allowedUri.host &&
            target.port == allowedUri.port;
        return sameOrigin ? NavigationActionPolicy.ALLOW : NavigationActionPolicy.CANCEL;
      },
      onWebViewCreated: (controller) {
        _webCtrl = controller;
        controller.addJavaScriptHandler(
          handlerName: 'mohaiBridge',
          callback: dispatcher.handleRawArgs,
        );
      },
      onLoadStop: (_, __) {
        if (widget.pushSnapshots) _pushSnapshotToWeb();
      },
    );
    if (!widget.interactive) {
      return IgnorePointer(child: ExcludeFocus(child: webView));
    }
    return webView;
  }
}
