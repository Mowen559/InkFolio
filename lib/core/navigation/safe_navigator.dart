import 'package:flutter/material.dart';
import 'safe_navigator_dedupe.dart';

export 'safe_navigator_dedupe.dart' show RouteDedupeObserver, SafeNavigatorDedupe;

/// 根路由与页面弹出/去重推入安全守卫，防止单路由栈底误弹空及相同页面反复叠栈
class SafeNavigator {
  SafeNavigator._();

  static RouteDedupeObserver get observer => SafeNavigatorDedupe.observer;

  static String canonicalParamsSignature(Map<String, dynamic>? params) =>
      SafeNavigatorDedupe.canonicalParamsSignature(params);

  static String deepAppRouteKey(String appId, String pageKey, [Map<String, dynamic>? params]) =>
      SafeNavigatorDedupe.deepAppRouteKey(appId, pageKey, params);

  static Future<T?> runWithNavLock<T>(
    String key,
    Future<T?> Function() action, {
    Duration leaseTimeout = SafeNavigatorDedupe.defaultLease,
  }) =>
      SafeNavigatorDedupe.runWithNavLock<T>(key, action, leaseTimeout: leaseTimeout);

  static Future<T?> pushUnique<T extends Object?>(
    BuildContext context,
    Route<T> route, {
    required String dedupeKey,
    bool rootNavigator = false,
    Duration cooldown = SafeNavigatorDedupe.defaultCooldown,
  }) =>
      SafeNavigatorDedupe.pushUnique<T>(
        context,
        route,
        dedupeKey: dedupeKey,
        rootNavigator: rootNavigator,
        cooldown: cooldown,
      );

  static Future<T?> pushNamedUnique<T extends Object?>(
    BuildContext context,
    String routeName, {
    Object? arguments,
    String? dedupeKey,
    bool rootNavigator = false,
    Duration cooldown = SafeNavigatorDedupe.defaultCooldown,
  }) =>
      SafeNavigatorDedupe.pushNamedUnique<T>(
        context,
        routeName,
        arguments: arguments,
        dedupeKey: dedupeKey,
        rootNavigator: rootNavigator,
        cooldown: cooldown,
      );

  static Future<T?> pushReplacementUnique<T extends Object?, TO extends Object?>(
    BuildContext context,
    Route<T> route, {
    required String dedupeKey,
    TO? result,
    bool rootNavigator = false,
  }) =>
      SafeNavigatorDedupe.pushReplacementUnique<T, TO>(
        context,
        route,
        dedupeKey: dedupeKey,
        result: result,
        rootNavigator: rootNavigator,
      );

  /// 安全弹出当前路由；仅当目标 `Navigator` 存在且 `canPop()` 为真时才执行 `pop`
  static bool safePop<T extends Object?>(
    BuildContext? context, [
    T? result,
    bool rootNavigator = false,
  ]) {
    if (context == null || !context.mounted) return false;
    final nav = Navigator.maybeOf(context, rootNavigator: rootNavigator);
    if (nav == null || !nav.canPop()) return false;
    nav.pop<T>(result);
    return true;
  }

  /// 通过显式 `NavigatorState` 安全弹出，栈底仅剩根路由时静默忽略
  static bool safePopState<T extends Object?>(NavigatorState? nav, [T? result]) {
    if (nav == null || !nav.mounted || !nav.canPop()) return false;
    nav.pop<T>(result);
    return true;
  }

  /// 安全调用 `maybePop`，在无可用 `Navigator` 或处于不可退出的根路由时不会清空路由历史
  static Future<bool> safeMaybePop<T extends Object?>(
    BuildContext? context, [
    T? result,
    bool rootNavigator = false,
  ]) async {
    if (context == null || !context.mounted) return false;
    final nav = Navigator.maybeOf(context, rootNavigator: rootNavigator);
    if (nav == null || !nav.canPop()) return false;
    return nav.maybePop<T>(result);
  }
}
