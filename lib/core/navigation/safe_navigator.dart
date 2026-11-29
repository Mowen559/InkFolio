import 'package:flutter/material.dart';

/// 根路由与页面弹出安全守卫，防止在单路由栈底或重入回调中误调 `pop()` 清空 `Navigator._history`
class SafeNavigator {
  SafeNavigator._();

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
