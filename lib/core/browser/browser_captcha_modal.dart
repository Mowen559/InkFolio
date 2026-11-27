import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../database/app_database.dart';
import '../engine/hiker_network_bridge.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import 'service/captcha_probe_scripts.dart';
import 'webview_scroll_support.dart';

/// 源站人机验证与 WAF/Cloudflare 过盾半屏模态窗
///
/// 具备实时加载进度指示、Cookie+DOM 联合探针、双向凭证回填及防泄漏生命周期管理。
class BrowserCaptchaModal {
  BrowserCaptchaModal._();

  static Future<bool> show(
    BuildContext context, {
    required String url,
    String title = '安全人机验证',
    String? ruleTitle,
    String? ua,
    VoidCallback? onVerified,
  }) async {
    final completer = Completer<bool>();
    final effectiveUa = AppHttpClient.resolveUserAgent(
      (ua != null && ua.trim().isNotEmpty) ? ua : 'mobile',
    );
    final normalizedUrl = HikerNetworkBridge.normalizeCaptchaUrl(url);
    final targetUrl = normalizedUrl.isNotEmpty ? normalizedUrl : url.trim();

    InAppWebViewController? webViewController;
    Timer? probeTimer;
    bool isCompleted = false;
    double loadProgress = 0.0;
    String displayHost = Uri.tryParse(targetUrl)?.host ?? targetUrl;
    final initialCookieNames = <String>{};
    int lastLoadStartMs = DateTime.now().millisecondsSinceEpoch;
    bool capturedInitialCookies = false;
    final initialScripts = CaptchaProbeScripts.buildInitialScripts();

    Future<void> handlePassVerified(
      InAppWebViewController controller,
      WebUri? uri,
      BuildContext modalContext,
    ) async {
      if (isCompleted) return;
      isCompleted = true;
      probeTimer?.cancel();
      probeTimer = null;

      await _syncVerifiedCookies(controller, uri, ruleTitle, effectiveUa);

      if (modalContext.mounted && Navigator.of(modalContext).canPop()) {
        Navigator.of(modalContext).pop();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('安全人机验证已通过，凭证已自动同步'),
            duration: Duration(seconds: 2),
            backgroundColor: Colors.green,
          ),
        );
      }
      onVerified?.call();
      if (!completer.isCompleted) completer.complete(true);
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) => Container(
          height: MediaQuery.of(ctx).size.height * 0.85,
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            children: [
              _buildHeader(
                title: title,
                displayHost: displayHost,
                onClose: () {
                  probeTimer?.cancel();
                  Navigator.of(ctx).pop();
                  if (!completer.isCompleted) completer.complete(false);
                },
              ),
              if (loadProgress > 0 && loadProgress < 1.0)
                LinearProgressIndicator(value: loadProgress, minHeight: 2.5)
              else
                const Divider(height: 1),
              Expanded(
                child: InAppWebView(
                  gestureRecognizers: WebviewScrollSupport.buildGestureRecognizers(
                    isCompactCard: false,
                  ),
                  initialUrlRequest: URLRequest(url: WebUri(targetUrl)),
                  initialUserScripts: initialScripts,
                  initialSettings: InAppWebViewSettings(
                    userAgent: effectiveUa,
                    javaScriptEnabled: true,
                    mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                    isInspectable: true,
                  ),
                  onWebViewCreated: (c) {
                    webViewController = c;
                    probeTimer?.cancel();
                    probeTimer = Timer.periodic(const Duration(milliseconds: 800), (_) async {
                      if (isCompleted || webViewController == null) return;
                      final verdict = await CaptchaProbeScripts.probeController(
                        webViewController!,
                        initialCookieNames: initialCookieNames,
                        elapsedSinceLoadMs: DateTime.now().millisecondsSinceEpoch - lastLoadStartMs,
                      );
                      final currUri = await webViewController?.getUrl();
                      if (verdict.passed && currUri != null && modalCtx.mounted) {
                        await handlePassVerified(webViewController!, currUri, modalCtx);
                      }
                    });
                  },
                  onProgressChanged: (_, p) {
                    if (modalCtx.mounted) setModalState(() => loadProgress = p / 100);
                  },
                  onLoadStart: (_, uri) async {
                    lastLoadStartMs = DateTime.now().millisecondsSinceEpoch;
                    if (!capturedInitialCookies && uri != null && uri.host.isNotEmpty) {
                      capturedInitialCookies = true;
                      try {
                        final existing = await CookieManager.instance().getCookies(url: uri);
                        for (final c in existing) {
                          if (c.name.isNotEmpty) initialCookieNames.add(c.name);
                        }
                      } catch (_) {}
                    }
                    if (uri != null && uri.host.isNotEmpty && modalCtx.mounted) {
                      setModalState(() => displayHost = uri.host);
                    }
                  },
                  onLoadStop: (controller, uri) async {
                    if (uri == null || isCompleted) return;
                    final verdict = await CaptchaProbeScripts.probeController(
                      controller,
                      initialCookieNames: initialCookieNames,
                      elapsedSinceLoadMs: DateTime.now().millisecondsSinceEpoch - lastLoadStartMs,
                    );
                    if (verdict.passed && modalCtx.mounted) {
                      await handlePassVerified(controller, uri, modalCtx);
                    }
                  },
                ),
              ),
              _buildFooter(
                ctx: ctx,
                onReload: () => webViewController?.reload(),
                onManualConfirm: () async {
                  if (webViewController != null) {
                    await handlePassVerified(webViewController!, null, modalCtx);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );

    probeTimer?.cancel();
    return completer.isCompleted ? await completer.future : false;
  }

  static Future<void> _syncVerifiedCookies(
    InAppWebViewController controller,
    WebUri? uri,
    String? ruleTitle,
    String effectiveUa,
  ) async {
    try {
      final targetUri = uri ?? await controller.getUrl();
      if (targetUri == null) return;
      final parsed = Uri.parse(targetUri.toString());
      String domCookie = '';
      try {
        domCookie = (await controller.evaluateJavascript(source: 'document.cookie || ""'))?.toString() ?? '';
      } catch (_) {}
      final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
        parsed,
        ruleTitle: ruleTitle,
        userAgent: effectiveUa,
        hasActiveWebView: true,
        domCookieFallback: domCookie,
      );
      if (parsed.host.isNotEmpty) {
        HikerNetworkBridge.resetHostFailure(parsed.host);
      }
      if (cookieStr.isNotEmpty) {
        await AppDatabase.instance.putVar('cookie', cookieStr);
        if (ruleTitle != null && ruleTitle.isNotEmpty) {
          await AppDatabase.instance.putVar('$ruleTitle@cookie', cookieStr);
        }
        if (cookieStr.contains('captcha_login_sign')) {
          await AppDatabase.instance.putVar('qv_ck', cookieStr);
          if (ruleTitle != null && ruleTitle.isNotEmpty) {
            await AppDatabase.instance.putVar('$ruleTitle@qv_ck', cookieStr);
          }
        }
      }
    } catch (e) {
      debugPrint('[BrowserCaptchaModal] Cookie 持久化异常: $e');
    }
  }

  static Widget _buildHeader({
    required String title,
    required String displayHost,
    required VoidCallback onClose,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.security, color: Colors.indigo, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '检测到验证盾 ($displayHost)，请在下方完成人机验证',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(icon: const Icon(Icons.close), tooltip: '关闭', onPressed: onClose),
          ],
        ),
      );

  static Widget _buildFooter({
    required BuildContext ctx,
    required VoidCallback onReload,
    required VoidCallback onManualConfirm,
  }) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(ctx).cardColor,
          border: Border(top: BorderSide(color: Theme.of(ctx).dividerColor.withOpacity(0.1))),
        ),
        child: Row(
          children: [
            IconButton(icon: const Icon(Icons.refresh, size: 20), tooltip: '重新加载页面', onPressed: onReload),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '若已手动点击验证完成，可点击右侧按钮直接放行',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.check_circle_outline, size: 16),
              label: const Text('我已完成验证'),
              onPressed: onManualConfirm,
            ),
          ],
        ),
      );
}
