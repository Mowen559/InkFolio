import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../database/app_database.dart';
import '../../engine/hiker_network_bridge.dart';
import '../../network/http_client.dart';
import '../../network/hybrid_cookie_bridge.dart';
import 'captcha_probe_scripts.dart';

/// 人机验证过盾半屏模态窗：实时探针感知、Cookie 回填持久化与 403/404 受阻识别
class CaptchaModalSheet {
  CaptchaModalSheet._();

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
      ua,
      preferDesktopFallback:
          Platform.isWindows || Platform.isMacOS || Platform.isLinux,
    );

    final normalizedUrl = HikerNetworkBridge.normalizeCaptchaUrl(url);
    final targetUrl = normalizedUrl.isNotEmpty ? normalizedUrl : url.trim();
    final initialScripts = CaptchaProbeScripts.buildInitialScripts();

    InAppWebViewController? webViewController;
    Timer? probeTimer;
    bool isCompleted = false;

    Future<void> handlePassVerified(
      InAppWebViewController controller,
      WebUri? uri,
      BuildContext modalContext,
    ) async {
      if (isCompleted) return;
      isCompleted = true;
      probeTimer?.cancel();
      probeTimer = null;

      await _syncCookies(controller, uri, ruleTitle, effectiveUa);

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
      builder: (ctx) {
        String? blockedError;
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return Container(
              height: MediaQuery.of(ctx).size.height * 0.85,
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  _buildHeader(
                    title: title,
                    blockedError: blockedError,
                    onClose: () {
                      probeTimer?.cancel();
                      Navigator.of(ctx).pop();
                      if (!completer.isCompleted) completer.complete(false);
                    },
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: InAppWebView(
                      initialUrlRequest: URLRequest(url: WebUri(targetUrl)),
                      initialUserScripts: initialScripts,
                      initialSettings: InAppWebViewSettings(
                        userAgent: effectiveUa,
                        javaScriptEnabled: true,
                        mixedContentMode:
                            MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                        isInspectable: true,
                      ),
                      shouldOverrideUrlLoading: (_, navigationAction) async {
                        final uri = navigationAction.request.url;
                        if (uri != null) {
                          final uriStr = uri.toString().toLowerCase();
                          if (uriStr.contains('404.html') ||
                              uriStr.endsWith('/404')) {
                            debugPrint(
                                '[HikerBrowserService] 拦截恶意 404.html 重定向: $uri');
                            return NavigationActionPolicy.CANCEL;
                          }
                          final scheme = uri.scheme.toLowerCase();
                          if (scheme != 'http' &&
                              scheme != 'https' &&
                              scheme != 'about' &&
                              scheme != 'data') {
                            return NavigationActionPolicy.CANCEL;
                          }
                        }
                        return NavigationActionPolicy.ALLOW;
                      },
                      onReceivedHttpError: (_, request, errorResponse) async {
                        if (request.isForMainFrame == true) {
                          if (errorResponse.statusCode == 403) {
                            setModalState(() => blockedError = '403');
                          } else if (errorResponse.statusCode == 404 ||
                              errorResponse.statusCode == 405) {
                            setModalState(() => blockedError = '404');
                          }
                        }
                      },
                      onWebViewCreated: (c) {
                        webViewController = c;
                        probeTimer?.cancel();
                        probeTimer = Timer.periodic(
                          const Duration(milliseconds: 800),
                          (_) => _runProbeTick(
                            controller: webViewController,
                            isCompleted: () => isCompleted,
                            modalCtx: modalCtx,
                            blockedError: () => blockedError,
                            onBlocked: (err) =>
                                setModalState(() => blockedError = err),
                            onPassed: (ctrl, uri) =>
                                handlePassVerified(ctrl, uri, modalCtx),
                          ),
                        );
                      },
                      onLoadStop: (controller, uri) async {
                        if (uri == null || isCompleted) return;
                        await _handleLoadStop(
                          controller: controller,
                          uri: uri,
                          modalCtx: modalCtx,
                          blockedError: () => blockedError,
                          onBlocked: (err) =>
                              setModalState(() => blockedError = err),
                          onPassed: (ctrl, targetUri) =>
                              handlePassVerified(ctrl, targetUri, modalCtx),
                        );
                      },
                    ),
                  ),
                  _buildFooter(
                    ctx: ctx,
                    blockedError: blockedError,
                    onReload: () {
                      setModalState(() => blockedError = null);
                      webViewController?.reload();
                    },
                    onGoHome: () async {
                      final curr = await webViewController?.getUrl();
                      if (curr != null) {
                        setModalState(() => blockedError = null);
                        final rootUri = Uri(
                          scheme: curr.scheme,
                          host: curr.host,
                          port: curr.hasPort ? curr.port : null,
                          path: '/',
                        );
                        await webViewController?.loadUrl(
                          urlRequest: URLRequest(url: WebUri.uri(rootUri)),
                        );
                      }
                    },
                    onConfirm: () async {
                      if (blockedError != null) {
                        probeTimer?.cancel();
                        Navigator.of(modalCtx).pop();
                        if (!completer.isCompleted) completer.complete(false);
                        return;
                      }
                      if (webViewController != null) {
                        await handlePassVerified(
                            webViewController!, null, modalCtx);
                      }
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    probeTimer?.cancel();
    return completer.isCompleted ? await completer.future : false;
  }

  static Future<void> _syncCookies(
    InAppWebViewController controller,
    WebUri? uri,
    String? ruleTitle,
    String effectiveUa,
  ) async {
    try {
      final targetUri = uri ?? await controller.getUrl();
      if (targetUri == null) return;
      final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
        Uri.parse(targetUri.toString()),
        ruleTitle: ruleTitle,
        userAgent: effectiveUa,
      );
      if (cookieStr.isEmpty) return;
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
    } catch (e) {
      debugPrint('[HikerBrowserService] Cookie 持久化异常: $e');
    }
  }

  static Future<void> _runProbeTick({
    required InAppWebViewController? controller,
    required bool Function() isCompleted,
    required BuildContext modalCtx,
    required String? Function() blockedError,
    required void Function(String err) onBlocked,
    required Future<void> Function(InAppWebViewController ctrl, WebUri uri)
        onPassed,
  }) async {
    if (isCompleted() || controller == null) return;
    try {
      final currUri = await controller.getUrl();
      if (currUri == null) return;

      final cookies = await CookieManager.instance().getCookies(url: currUri);
      final hasCfClearance = cookies.any((c) =>
          c.name == 'cf_clearance' ||
          c.name == '__cf_bm' ||
          c.name.contains('verify_back_url'));

      final pageTitle = await controller.getTitle() ?? '';
      final isStillShieldTitle = pageTitle.contains('Just a moment') ||
          pageTitle.contains('Checking your browser') ||
          pageTitle.contains('Attention Required') ||
          pageTitle.contains('系统安全验证');

      bool domPassed = false;
      try {
        final evalRes = await controller.evaluateJavascript(
          source: CaptchaProbeScripts.domProbeJs,
        );
        if (evalRes is Map) {
          domPassed = evalRes['passed'] == true;
          final isError = evalRes['isError'] == true;
          final errType = evalRes['errorType']?.toString() ?? '';
          if (isError && errType.isNotEmpty && blockedError() != errType) {
            onBlocked(errType);
          }
        } else {
          domPassed = evalRes == true || evalRes == 'true';
        }
      } catch (_) {}

      if (modalCtx.mounted &&
          blockedError() == null &&
          (hasCfClearance || (domPassed && !isStillShieldTitle))) {
        await onPassed(controller, currUri);
      }
    } catch (_) {}
  }

  static Future<void> _handleLoadStop({
    required InAppWebViewController controller,
    required WebUri uri,
    required BuildContext modalCtx,
    required String? Function() blockedError,
    required void Function(String err) onBlocked,
    required Future<void> Function(InAppWebViewController ctrl, WebUri uri)
        onPassed,
  }) async {
    try {
      final pageTitle = await controller.getTitle() ?? '';
      final lowerTitle = pageTitle.toLowerCase();
      if (lowerTitle.contains('403 forbidden') || lowerTitle == '403') {
        if (modalCtx.mounted) onBlocked('403');
        return;
      }
      if (lowerTitle.contains('404 not found') || lowerTitle == '404') {
        if (modalCtx.mounted) onBlocked('404');
        return;
      }

      final cookies = await CookieManager.instance().getCookies(url: uri);
      final hasPassedCookie = cookies.any((c) =>
          c.name.contains('cf_clearance') ||
          c.name.contains('__cf_bm') ||
          c.name.contains('verify_back_url') ||
          c.name.contains('captcha_login_sign'));
      final isVerifyPage = pageTitle.contains('系统安全验证') ||
          uri.toString().contains('challenge') ||
          uri.toString().contains('captcha');

      if (modalCtx.mounted &&
          blockedError() == null &&
          hasPassedCookie &&
          !isVerifyPage) {
        await onPassed(controller, uri);
      }
    } catch (_) {}
  }

  static Widget _buildHeader({
    required String title,
    required String? blockedError,
    required VoidCallback onClose,
  }) {
    final subtitle = blockedError == '403'
        ? '源站返回 403 Forbidden（当前 IP 或环境被源站拒绝，非人机验证）'
        : (blockedError == '404'
            ? '源站返回 404 Not Found（请求接口已失效，非人机验证）'
            : (blockedError != null
                ? '源站返回服务器异常 ($blockedError)，非人机验证'
                : '检测到 Cloudflare / WAF 验证盾，请在下方点击完成验证'));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(
            blockedError != null
                ? Icons.warning_amber_rounded
                : Icons.security,
            color:
                blockedError != null ? Colors.amber.shade700 : Colors.indigo,
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    color: blockedError != null
                        ? Colors.amber.shade900
                        : Colors.grey,
                    fontWeight: blockedError != null
                        ? FontWeight.w500
                        : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: '关闭',
            onPressed: onClose,
          ),
        ],
      ),
    );
  }

  static Widget _buildFooter({
    required BuildContext ctx,
    required String? blockedError,
    required VoidCallback onReload,
    required VoidCallback onGoHome,
    required VoidCallback onConfirm,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(ctx).cardColor,
        border: Border(
          top: BorderSide(color: Theme.of(ctx).dividerColor.withOpacity(0.1)),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            tooltip: '重新加载页面',
            onPressed: onReload,
          ),
          IconButton(
            icon: const Icon(Icons.home_outlined, size: 20),
            tooltip: '返回源站主页',
            onPressed: onGoHome,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              blockedError != null
                  ? '源站已阻断或接口不存在，无需继续验证'
                  : '若已手动点击验证完成，可点击右侧按钮直接放行',
              style: TextStyle(
                fontSize: 11,
                color: blockedError != null ? Colors.red.shade400 : Colors.grey,
              ),
            ),
          ),
          FilledButton.tonalIcon(
            icon: Icon(
              blockedError != null ? Icons.close : Icons.check_circle_outline,
              size: 16,
            ),
            label: Text(blockedError != null ? '源站受阻，关闭' : '我已完成验证'),
            style: blockedError != null
                ? FilledButton.styleFrom(
                    backgroundColor: Colors.red.withOpacity(0.12),
                    foregroundColor: Colors.red.shade700,
                  )
                : null,
            onPressed: onConfirm,
          ),
        ],
      ),
    );
  }
}
