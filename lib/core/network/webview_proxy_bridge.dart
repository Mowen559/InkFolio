import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 跨端内置 WebView 代理同步桥
///
/// - Android：通过 Chromium `ProxyController.setProxyOverride` 直接实现真·应用内全局（不改系统 VPN/代理）；
/// - 桌面端（Windows WebView2 / macOS / Linux）：准确报告 `webViewProxyMode`，告知上层是否已借由系统代理覆盖浏览器网页。
class WebViewProxyBridge {
  WebViewProxyBridge._();
  static final WebViewProxyBridge instance = WebViewProxyBridge._();

  bool _androidOverrideApplied = false;

  String describeMode({
    required bool runtimeRunning,
    required bool systemProxyEnabled,
  }) {
    if (!runtimeRunning) return 'inactive';
    if (!kIsWeb && Platform.isAndroid) {
      return _androidOverrideApplied ? 'in_app_controller' : 'inactive';
    }
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return systemProxyEnabled ? 'active_via_system_proxy' : 'system_proxy_required';
    }
    return 'unsupported';
  }

  Future<bool> applyLoopbackProxy(int port) async {
    if (kIsWeb || !Platform.isAndroid || port <= 0) return false;
    try {
      final supported = await WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE);
      if (!supported) return false;
      await ProxyController.instance().setProxyOverride(
        settings: ProxySettings(
          proxyRules: [ProxyRule(url: 'http://127.0.0.1:$port')],
          bypassRules: const ['localhost', '127.0.0.1', '10.*', '192.168.*', '<local>'],
        ),
      );
      _androidOverrideApplied = true;
      return true;
    } catch (_) {
      _androidOverrideApplied = false;
      return false;
    }
  }

  Future<void> clearProxy() async {
    if (kIsWeb || !Platform.isAndroid || !_androidOverrideApplied) return;
    try {
      await ProxyController.instance().clearProxyOverride();
    } catch (_) {}
    _androidOverrideApplied = false;
  }
}
