import 'dart:async';
import 'package:flutter/foundation.dart';
import '../network/managed_proxy_runtime_service.dart';
import 'browser_debug_bridge.dart';
import 'managed_proxy_bridge.dart';
import 'subtitle_transform_bridge.dart';

/// 命名空间能力调用上下文
class BridgeNamespaceCallContext {
  final String providerId;
  final List<String> grantedPermissions;

  const BridgeNamespaceCallContext({
    required this.providerId,
    required this.grantedPermissions,
  });
}

typedef BridgeNamespaceHandler = Future<Map<String, dynamic>> Function(
  String action,
  Map<String, dynamic> payload,
  BridgeNamespaceCallContext context,
);

/// 可插拔原生能力命名空间注册项（供未来 `aria2` / `ffmpeg` / `rclone` 等零侵入接入）
class BridgeNamespaceRegistration {
  final String namespace;
  final String requiredPermission;
  final String permissionLabel;
  final bool isSensitive;
  final BridgeNamespaceHandler handler;
  final BridgeEventEnvelope Function()? initialEventBuilder;

  const BridgeNamespaceRegistration({
    required this.namespace,
    required this.requiredPermission,
    required this.permissionLabel,
    this.isSensitive = true,
    required this.handler,
    this.initialEventBuilder,
  });
}

/// 统一桥接事件信封（由 `BridgeEventHub` 统一广播至已授权的 WebBundle 承载器）
class BridgeEventEnvelope {
  final String eventName;
  final String? legacyGlobalHook;
  final Map<String, dynamic> payload;
  final String? requiredPermission;

  const BridgeEventEnvelope({
    required this.eventName,
    this.legacyGlobalHook,
    required this.payload,
    this.requiredPermission,
  });
}

/// 全局桥接事件总线（替代在 `SlotCarrierHost` 中逐个硬编码监听领域单例）
class BridgeEventHub {
  BridgeEventHub._();
  static final BridgeEventHub instance = BridgeEventHub._();

  final StreamController<BridgeEventEnvelope> _controller =
      StreamController<BridgeEventEnvelope>.broadcast();

  Stream<BridgeEventEnvelope> get stream => _controller.stream;

  void emit({
    required String eventName,
    String? legacyGlobalHook,
    required Map<String, dynamic> payload,
    String? requiredPermission,
  }) {
    if (_controller.isClosed) return;
    _controller.add(BridgeEventEnvelope(
      eventName: eventName.trim(),
      legacyGlobalHook: legacyGlobalHook,
      payload: Map<String, dynamic>.from(payload),
      requiredPermission: requiredPermission,
    ));
  }
}

/// 上层统一插件能力命名空间注册中心（新增原生能力模块仅需 `register(...)` 一行，零修改分发器与宿主容器）
class BridgeNamespaceRegistry {
  BridgeNamespaceRegistry._();
  static final BridgeNamespaceRegistry instance = BridgeNamespaceRegistry._();

  final Map<String, BridgeNamespaceRegistration> _namespaces = {};
  final Map<String, BridgeNamespaceRegistration> _byPermission = {};
  bool _builtinsAttached = false;

  void register(BridgeNamespaceRegistration reg) {
    final ns = reg.namespace.trim();
    final perm = reg.requiredPermission.trim();
    if (ns.isEmpty || perm.isEmpty) return;
    _namespaces[ns] = reg;
    _byPermission[perm] = reg;
  }

  void unregister(String namespace) {
    final removed = _namespaces.remove(namespace.trim());
    if (removed != null) {
      _byPermission.remove(removed.requiredPermission.trim());
    }
  }

  BridgeNamespaceRegistration? resolve(String namespace) =>
      _namespaces[namespace.trim()];

  List<String> get registeredNamespaces => _namespaces.keys.toList()..sort();

  bool isAllowedPermission(String permission) =>
      _byPermission.containsKey(permission.trim());

  bool isSensitivePermission(String permission) =>
      _byPermission[permission.trim()]?.isSensitive ?? false;

  String? labelOfPermission(String permission) =>
      _byPermission[permission.trim()]?.permissionLabel;

  /// 按 `<namespace>.<action>` 路由并强制 fail-closed 权限校验；未命中返回 `null`
  Future<Map<String, dynamic>?> tryDispatch(
    String method,
    Map<String, dynamic> payload,
    BridgeNamespaceCallContext context,
  ) async {
    final dot = method.indexOf('.');
    if (dot <= 0 || dot >= method.length - 1) return null;
    final ns = method.substring(0, dot).trim();
    final action = method.substring(dot + 1).trim();
    final reg = _namespaces[ns];
    if (reg == null) return null;
    if (!context.grantedPermissions.contains(reg.requiredPermission)) {
      return {'ok': false, 'message': '未授权 ${reg.requiredPermission}'};
    }
    try {
      return await reg.handler(action, payload, context);
    } catch (e) {
      return {'ok': false, 'message': '$ns.$action 执行失败: $e'};
    }
  }

  /// 幂等注册内置受控能力域（`browser` 与 `proxy`），并接入统一 `BridgeEventHub`
  void ensureBuiltinsRegistered() {
    if (_builtinsAttached) return;
    _builtinsAttached = true;

    register(BridgeNamespaceRegistration(
      namespace: 'browser',
      requiredPermission: 'browser.debug',
      permissionLabel: '监听墨海浏览器控制台日志与网络请求（自动脱敏 Cookie/鉴权头），并允许在当前网页执行调试脚本',
      handler: (action, payload, ctx) => BrowserDebugBridge.instance.dispatchBridgeAction(
        action,
        payload,
        grantedPermissions: ctx.grantedPermissions,
      ),
      initialEventBuilder: () => BridgeEventEnvelope(
        eventName: 'browserDebug',
        legacyGlobalHook: '__mohaiOnBrowserDebug',
        payload: BrowserDebugBridge.instance.buildStateSnapshot(),
        requiredPermission: 'browser.debug',
      ),
    ));

    register(BridgeNamespaceRegistration(
      namespace: 'proxy',
      requiredPermission: 'proxy.manage',
      permissionLabel: '托管本机代理内核（Mihomo / sing-box）、导入订阅配置并切换应用内/系统代理',
      handler: (action, payload, ctx) => ManagedProxyBridge.instance.dispatchBridgeAction(
        action,
        payload,
        grantedPermissions: ctx.grantedPermissions,
        providerId: ctx.providerId,
      ),
      initialEventBuilder: () => BridgeEventEnvelope(
        eventName: 'proxyStatus',
        legacyGlobalHook: '__mohaiOnProxyStatus',
        payload: ManagedProxyRuntimeService.instance.buildStatusSnapshot(),
        requiredPermission: 'proxy.manage',
      ),
    ));

    register(BridgeNamespaceRegistration(
      namespace: 'subtitle',
      requiredPermission: 'subtitle.transform',
      permissionLabel: '读取当前播放字幕文本与时间轴（不含视频直链与 Cookie），并回写双语或翻译覆盖字幕',
      handler: (action, payload, ctx) => SubtitleTransformBridge.instance.dispatchBridgeAction(
        action,
        payload,
        providerId: ctx.providerId,
      ),
      initialEventBuilder: () => BridgeEventEnvelope(
        eventName: 'subtitleCueChanged',
        payload: SubtitleTransformBridge.instance.buildStateSnapshot(),
        requiredPermission: 'subtitle.transform',
      ),
    ));

    SubtitleTransformBridge.instance.addListener(() {
      BridgeEventHub.instance.emit(
        eventName: 'subtitleCueChanged',
        payload: SubtitleTransformBridge.instance.buildStateSnapshot(),
        requiredPermission: 'subtitle.transform',
      );
    });

    BrowserDebugBridge.instance.addListener(() {
      BridgeEventHub.instance.emit(
        eventName: 'browserDebug',
        legacyGlobalHook: '__mohaiOnBrowserDebug',
        payload: BrowserDebugBridge.instance.buildStateSnapshot(),
        requiredPermission: 'browser.debug',
      );
    });
    ManagedProxyRuntimeService.instance.addListener(() {
      BridgeEventHub.instance.emit(
        eventName: 'proxyStatus',
        legacyGlobalHook: '__mohaiOnProxyStatus',
        payload: ManagedProxyRuntimeService.instance.buildStatusSnapshot(),
        requiredPermission: 'proxy.manage',
      );
    });
  }

  /// 返回已授权命名空间的初始状态事件列表（供 WebView `onLoadStop` 首帧推送）
  List<BridgeEventEnvelope> buildInitialEvents(List<String> grantedPermissions) {
    final out = <BridgeEventEnvelope>[];
    for (final reg in _namespaces.values) {
      if (reg.initialEventBuilder != null && grantedPermissions.contains(reg.requiredPermission)) {
        out.add(reg.initialEventBuilder!());
      }
    }
    return out;
  }

  @visibleForTesting
  void clearCustomForTest(Iterable<String> namespaces) {
    for (final ns in namespaces) {
      unregister(ns);
    }
  }
}
