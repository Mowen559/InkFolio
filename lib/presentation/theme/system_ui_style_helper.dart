import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/appearance_config_service.dart';

/// 集中管理系统状态栏和导航栏的透明 Edge-to-Edge 样式与图标亮度。
class SystemUiStyleHelper {
  SystemUiStyleHelper._();

  static SystemUiOverlayStyle overlayStyle(
    Brightness brightness, {
    bool forceLightStatusBar = false,
    AppStatusBarMode? statusBarMode,
  }) {
    final isDark = brightness == Brightness.dark;
    final resolvedMode = statusBarMode ?? AppearanceConfigService.instance.statusBarMode;
    final statusIconBrightness = switch (resolvedMode) {
      AppStatusBarMode.lightIcons => Brightness.light,
      AppStatusBarMode.darkIcons => Brightness.dark,
      _ => (isDark || forceLightStatusBar) ? Brightness.light : Brightness.dark,
    };
    final navIconBrightness = isDark ? Brightness.light : Brightness.dark;

    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
      statusBarIconBrightness: statusIconBrightness,
      statusBarBrightness: statusIconBrightness == Brightness.light ? Brightness.dark : Brightness.light,
      systemNavigationBarIconBrightness: navIconBrightness,
    );
  }

  static void applyEdgeToEdge({
    Brightness brightness = Brightness.light,
    bool forceLightStatusBar = false,
    AppStatusBarMode? statusBarMode,
  }) {
    final resolvedMode = statusBarMode ?? AppearanceConfigService.instance.statusBarMode;
    SystemChrome.setEnabledSystemUIMode(
      resolvedMode == AppStatusBarMode.hidden ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    SystemChrome.setSystemUIOverlayStyle(
      overlayStyle(
        brightness,
        forceLightStatusBar: forceLightStatusBar,
        statusBarMode: resolvedMode,
      ),
    );
  }

  static void restoreFromContext(
    BuildContext context, {
    bool forceLightStatusBar = false,
  }) {
    applyEdgeToEdge(
      brightness: Theme.of(context).brightness,
      forceLightStatusBar: forceLightStatusBar,
      statusBarMode: AppearanceConfigService.instance.statusBarMode,
    );
  }

  static void restoreFromPlatformBrightness({bool forceLightStatusBar = false}) {
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    applyEdgeToEdge(
      brightness: brightness,
      forceLightStatusBar: forceLightStatusBar,
      statusBarMode: AppearanceConfigService.instance.statusBarMode,
    );
  }
}
