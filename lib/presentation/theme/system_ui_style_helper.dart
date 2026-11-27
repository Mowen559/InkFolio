import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 跨平台系统状态栏与手势导航栏透明 Edge-to-Edge 样式协调器
class SystemUiStyleHelper {
  SystemUiStyleHelper._();

  /// 根据当前主题明暗度构造透明系统栏覆盖样式（消除底部黑/白对比度遮罩）
  static SystemUiOverlayStyle overlayStyle(
    Brightness brightness, {
    bool forceLightStatusBar = false,
  }) {
    final isDark = brightness == Brightness.dark;
    final statusIconBrightness = (isDark || forceLightStatusBar) ? Brightness.light : Brightness.dark;
    final navIconBrightness = isDark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: statusIconBrightness,
      statusBarBrightness: (isDark || forceLightStatusBar) ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: navIconBrightness,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    );
  }

  /// 全局启用透明 Edge-to-Edge 并应用匹配当前主题的系统栏样式
  static void applyEdgeToEdge({
    Brightness brightness = Brightness.light,
    bool forceLightStatusBar = false,
  }) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      overlayStyle(brightness, forceLightStatusBar: forceLightStatusBar),
    );
  }

  /// 退出全屏视频/阅读器时恢复主题对应的 Edge-to-Edge 透明系统栏
  static void restoreFromContext(BuildContext? context) {
    final brightness = context != null ? Theme.of(context).brightness : Brightness.light;
    applyEdgeToEdge(brightness: brightness);
  }

  /// 在无 BuildContext 生命周期钩子（如 dispose）中按系统亮度恢复透明 Edge-to-Edge 系统栏
  static void restoreFromPlatformBrightness() {
    applyEdgeToEdge(brightness: WidgetsBinding.instance.platformDispatcher.platformBrightness);
  }
}
