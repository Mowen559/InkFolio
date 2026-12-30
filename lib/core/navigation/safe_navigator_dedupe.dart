import 'dart:convert';
import 'package:flutter/material.dart';

/// 记录每个 Navigator 当前真实栈顶 Route 的轻量观察器，配合 [SafeNavigator] 防止同页叠加。
class RouteDedupeObserver extends NavigatorObserver {
  final Map<NavigatorState, Route<dynamic>> _topRoutes = {};
  final Map<NavigatorState, String> _pendingNamedKeys = {};
  final Expando<String> _routeKeys = Expando<String>('safe_nav_route_key');

  void setPendingKey(NavigatorState nav, String key) {
    _pendingNamedKeys[nav] = key;
  }

  void clearPendingKey(NavigatorState nav) {
    _pendingNamedKeys.remove(nav);
  }

  void attachKey(Route<dynamic> route, String key) {
    _routeKeys[route] = key;
  }

  String? keyOf(Route<dynamic>? route) {
    if (route == null) return null;
    return _routeKeys[route] ?? route.settings.name;
  }

  Route<dynamic>? topRouteOf(NavigatorState? nav) => nav == null ? null : _topRoutes[nav];

  String? topKeyOf(NavigatorState? nav) => keyOf(topRouteOf(nav));

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nav = navigator;
    if (nav == null) return;
    final pending = _pendingNamedKeys.remove(nav);
    if (pending != null && _routeKeys[route] == null) {
      _routeKeys[route] = pending;
    }
    _topRoutes[nav] = route;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nav = navigator;
    if (nav == null) return;
    if (previousRoute != null) {
      _topRoutes[nav] = previousRoute;
    } else {
      _topRoutes.remove(nav);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final nav = navigator;
    if (nav == null) return;
    final pending = _pendingNamedKeys.remove(nav);
    if (newRoute != null) {
      if (pending != null && _routeKeys[newRoute] == null) {
        _routeKeys[newRoute] = pending;
      }
      if (oldRoute == null || _topRoutes[nav] == oldRoute) {
        _topRoutes[nav] = newRoute;
      }
    } else if (_topRoutes[nav] == oldRoute) {
      _topRoutes.remove(nav);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final nav = navigator;
    if (nav == null) return;
    if (_topRoutes[nav] == route) {
      if (previousRoute != null) {
        _topRoutes[nav] = previousRoute;
      } else {
        _topRoutes.remove(nav);
      }
    }
  }

  @visibleForTesting
  void resetForTest() {
    _topRoutes.clear();
    _pendingNamedKeys.clear();
  }
}

/// 路由去重、异步防重入锁与参数规范化辅助实现。
class SafeNavigatorDedupe {
  SafeNavigatorDedupe._();

  static final RouteDedupeObserver observer = RouteDedupeObserver();
  static final Map<String, DateTime> _inFlightLocks = {};
  static final Map<String, DateTime> _recentPushes = {};
  static const Duration defaultCooldown = Duration(milliseconds: 450);
  static const Duration defaultLease = Duration(seconds: 4);

  /// 对路由参数做确定性规范化签名，避免因 Map 键顺序不同导致同页误判。
  static String canonicalParamsSignature(Map<String, dynamic>? params) {
    if (params == null || params.isEmpty) return '';
    final normalized = _normalizeValue(params);
    try {
      return jsonEncode(normalized);
    } catch (_) {
      return normalized.toString();
    }
  }

  static dynamic _normalizeValue(dynamic value) {
    if (value == null || value is num || value is bool || value is String) return value;
    if (value is List) return value.map(_normalizeValue).toList(growable: false);
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {
        for (final k in keys) k: _normalizeValue(value[k]),
      };
    }
    return value.toString();
  }

  /// 生成 DeepApp 路由唯一键，区分不同 appId / pageKey / 参数签名。
  static String deepAppRouteKey(String appId, String pageKey, [Map<String, dynamic>? params]) {
    final sig = canonicalParamsSignature(params);
    return sig.isEmpty ? 'deepapp:$appId:$pageKey' : 'deepapp:$appId:$pageKey:$sig';
  }

  /// 保护异步解析窗口（如 `resolveAppById`、`resolveSubpageTarget`），避免并发双推。
  static Future<T?> runWithNavLock<T>(
    String key,
    Future<T?> Function() action, {
    Duration leaseTimeout = defaultLease,
  }) async {
    final now = DateTime.now();
    _inFlightLocks.removeWhere((_, started) => now.difference(started) > leaseTimeout);
    if (_inFlightLocks.containsKey(key)) {
      debugPrint('[SafeNavigator] 拦截并发导航锁: $key');
      return null;
    }
    _inFlightLocks[key] = now;
    try {
      return await action();
    } finally {
      _inFlightLocks.remove(key);
    }
  }

  static bool shouldSkipPush(
    NavigatorState nav,
    String dedupeKey, {
    Duration cooldown = defaultCooldown,
  }) {
    final topKey = observer.topKeyOf(nav);
    if (topKey != null && topKey == dedupeKey) {
      debugPrint('[SafeNavigator] 拦截栈顶重复页面推入: $dedupeKey');
      return true;
    }
    final now = DateTime.now();
    final scopedKey = '${identityHashCode(nav)}|$dedupeKey';
    _recentPushes.removeWhere((_, at) => now.difference(at) > const Duration(seconds: 3));
    final lastAt = _recentPushes[scopedKey];
    if (lastAt != null && now.difference(lastAt) < cooldown) {
      debugPrint('[SafeNavigator] 拦截短时连点重复推入: $dedupeKey');
      return true;
    }
    return false;
  }

  static void recordPush(NavigatorState nav, String dedupeKey) {
    _recentPushes['${identityHashCode(nav)}|$dedupeKey'] = DateTime.now();
  }

  static Future<T?> pushUnique<T extends Object?>(
    BuildContext context,
    Route<T> route, {
    required String dedupeKey,
    bool rootNavigator = false,
    Duration cooldown = defaultCooldown,
  }) {
    if (!context.mounted) return Future<T?>.value(null);
    final nav = Navigator.maybeOf(context, rootNavigator: rootNavigator);
    if (nav == null || !nav.mounted) return Future<T?>.value(null);
    if (shouldSkipPush(nav, dedupeKey, cooldown: cooldown)) {
      return Future<T?>.value(null);
    }
    observer.attachKey(route, dedupeKey);
    recordPush(nav, dedupeKey);
    return nav.push<T>(route);
  }

  static Future<T?> pushNamedUnique<T extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
    String? dedupeKey,
    bool rootNavigator = false,
    Duration cooldown = defaultCooldown,
  }) {
    if (!context.mounted) return Future<T?>.value(null);
    final nav = Navigator.maybeOf(context, rootNavigator: rootNavigator);
    if (nav == null || !nav.mounted) return Future<T?>.value(null);
    final argSig = arguments is Map<String, dynamic>
        ? canonicalParamsSignature(arguments)
        : (arguments is Map
            ? canonicalParamsSignature(Map<String, dynamic>.from(arguments))
            : (arguments?.toString() ?? ''));
    final effectiveKey = dedupeKey ?? (argSig.isEmpty ? routeName : '$routeName:$argSig');
    if (shouldSkipPush(nav, effectiveKey, cooldown: cooldown)) {
      return Future<T?>.value(null);
    }
    observer.setPendingKey(nav, effectiveKey);
    recordPush(nav, effectiveKey);
    try {
      return nav.pushNamed<T>(routeName, arguments: arguments);
    } finally {
      observer.clearPendingKey(nav);
    }
  }

  static Future<T?> pushReplacementUnique<T extends Object?, TO extends Object?>(
    BuildContext context,
    Route<T> route, {
    required String dedupeKey,
    TO? result,
    bool rootNavigator = false,
  }) {
    if (!context.mounted) return Future<T?>.value(null);
    final nav = Navigator.maybeOf(context, rootNavigator: rootNavigator);
    if (nav == null || !nav.mounted) return Future<T?>.value(null);
    observer.attachKey(route, dedupeKey);
    recordPush(nav, dedupeKey);
    return nav.pushReplacement<T, TO>(route, result: result);
  }

  @visibleForTesting
  static void resetForTest() {
    observer.resetForTest();
    _inFlightLocks.clear();
    _recentPushes.clear();
  }
}
