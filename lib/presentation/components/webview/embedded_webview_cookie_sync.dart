import 'dart:convert';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/hiker_network_bridge.dart';
import '../../../core/network/hybrid_cookie_bridge.dart';
import 'embedded_webview_bridge.dart';

/// 公共 WebView Cookie 双向同步与站点数据清理辅助（供 HikerEmbeddedWebview 与 DslWebEmbedWidget 共用）
class EmbeddedWebviewCookieSync {
  EmbeddedWebviewCookieSync._();

  static Future<bool> syncFromController({
    required InAppWebViewController controller,
    required String effectiveUa,
    WebUri? uri,
    String? ruleTitle,
    EmbeddedWebviewBridge? bridge,
    bool forcePersist = false,
  }) async {
    try {
      final targetUri = uri ?? await controller.getUrl();
      if (targetUri == null) return false;
      final parsed = Uri.tryParse(targetUri.toString());
      if (parsed == null || parsed.host.isEmpty) return false;

      String domCookie = '';
      try {
        domCookie =
            (await controller.evaluateJavascript(source: 'document.cookie || ""'))?.toString() ?? '';
      } catch (_) {}

      final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
        parsed,
        ruleTitle: ruleTitle,
        userAgent: effectiveUa,
        hasActiveWebView: true,
        domCookieFallback: domCookie,
      );
      if (cookieStr.isEmpty) return false;

      HikerNetworkBridge.resetHostFailure(parsed.host);
      try {
        await controller.evaluateJavascript(
          source: 'window.__dcNativeCookie = ${jsonEncode(cookieStr)};',
        );
      } catch (_) {}
      await AppDatabase.instance.putVar('cookie', cookieStr);
      if (bridge != null) {
        await bridge.persistCookieSnapshot(
          host: parsed.host,
          cookieStr: cookieStr,
          force: forcePersist,
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> clearSiteData({
    InAppWebViewController? controller,
    String? url,
  }) async {
    Uri? target = (url != null && url.trim().isNotEmpty) ? Uri.tryParse(url.trim()) : null;
    if (target == null && controller != null) {
      try {
        final cur = await controller.getUrl();
        if (cur != null) target = Uri.tryParse(cur.toString());
      } catch (_) {}
    }
    if (target != null && target.host.isNotEmpty) {
      HybridCookieBridge.instance.removeDomainCookie(target.host);
      try {
        await CookieManager.instance().deleteCookies(url: WebUri('${target.scheme}://${target.host}'));
      } catch (_) {}
    } else {
      try {
        await CookieManager.instance().deleteAllCookies();
      } catch (_) {}
    }
    try {
      await controller?.evaluateJavascript(
        source: 'try{localStorage.clear();sessionStorage.clear();}catch(_){}',
      );
    } catch (_) {}
  }
}
