import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import '../../../core/network/http_client.dart';

/// 原生独立应用内授权窗口（Windows 下为真实 Win32 HWND + WebView2，具备原生系统焦点）
class _GitHubAuthInAppBrowser extends InAppBrowser {
  final ValueChanged<GitHubCallbackParams> onCallback;
  final VoidCallback onClosed;
  bool _handled = false;

  _GitHubAuthInAppBrowser({required this.onCallback, required this.onClosed});

  bool _intercept(String rawUrl) {
    if (_handled) return true;
    final parsed = CloudGitHubOAuthService.tryParseCallbackUri(rawUrl);
    if (parsed == null) return false;
    _handled = true;
    debugPrint('[GitHubNativePopup] intercepted callback (hasCode=${parsed.hasCode}, hasError=${parsed.hasError})');
    onCallback(parsed);
    Future<void>.microtask(() async {
      try {
        await close();
      } catch (_) {}
    });
    return true;
  }

  @override
  Future<NavigationActionPolicy?> shouldOverrideUrlLoading(NavigationAction navigationAction) async {
    final raw = navigationAction.request.url?.toString() ?? '';
    if (_intercept(raw)) return NavigationActionPolicy.CANCEL;
    return NavigationActionPolicy.ALLOW;
  }

  @override
  void onLoadStart(WebUri? url) {
    if (url != null) _intercept(url.toString());
  }

  @override
  void onUpdateVisitedHistory(WebUri? url, bool? isReload) {
    if (url != null) _intercept(url.toString());
  }

  @override
  void onLoadStop(WebUri? url) {
    if (url != null) _intercept(url.toString());
  }

  @override
  void onExit() {
    if (!_handled) {
      _handled = true;
      onClosed();
    }
  }
}

/// 桌面端原生 `InAppBrowser` 独立 GitHub 授权弹窗控制器（附轻量等待卡片与系统浏览器兜底）
class CloudGitHubNativePopup {
  CloudGitHubNativePopup._();

  static Future<({GitHubCallbackParams? params, bool useSystemBrowser})> show(
    BuildContext context, {
    required String authorizationUrl,
  }) async {
    final result = await showDialog<({GitHubCallbackParams? params, bool useSystemBrowser})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CloudGitHubNativePopupDialog(authorizationUrl: authorizationUrl),
    );
    return result ?? (params: null, useSystemBrowser: false);
  }
}

class _CloudGitHubNativePopupDialog extends StatefulWidget {
  final String authorizationUrl;
  const _CloudGitHubNativePopupDialog({required this.authorizationUrl});

  @override
  State<_CloudGitHubNativePopupDialog> createState() => _CloudGitHubNativePopupDialogState();
}

class _CloudGitHubNativePopupDialogState extends State<_CloudGitHubNativePopupDialog> {
  late final _GitHubAuthInAppBrowser _browser;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _browser = _GitHubAuthInAppBrowser(
      onCallback: (parsed) => _finish((params: parsed, useSystemBrowser: false)),
      onClosed: () => _finish((params: null, useSystemBrowser: false)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _openPopup());
  }

  Future<void> _openPopup() async {
    if (_finished || !mounted) return;
    final settings = InAppBrowserClassSettings(
      browserSettings: InAppBrowserSettings(
        windowType: WindowType.WINDOW,
        toolbarTopFixedTitle: '使用 GitHub 登录 — 墨海云笈',
        windowFrame: InAppWebViewRect(x: 240, y: 100, width: 560, height: 720),
      ),
      webViewSettings: InAppWebViewSettings(
        userAgent: AppHttpClient.platformDefaultUa,
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        thirdPartyCookiesEnabled: true,
        javaScriptCanOpenWindowsAutomatically: true,
        useShouldOverrideUrlLoading: true,
        isInspectable: true,
      ),
    );
    try {
      await _browser.openUrlRequest(
        urlRequest: URLRequest(url: WebUri(widget.authorizationUrl)),
        settings: settings,
      );
    } catch (e) {
      debugPrint('[GitHubNativePopup] open failed: $e');
      _finish((params: null, useSystemBrowser: true));
    }
  }

  void _finish(({GitHubCallbackParams? params, bool useSystemBrowser}) result) {
    if (_finished) return;
    _finished = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  Future<void> _closeAndFinish(bool useSystemBrowser) async {
    if (_finished) return;
    _finished = true;
    try {
      await _browser.close();
    } catch (_) {}
    if (mounted) {
      Navigator.of(context).pop((params: null, useSystemBrowser: useSystemBrowser));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('正在等待 GitHub 授权', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      content: const SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 6),
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(height: 14),
            Text(
              '已在应用内独立授权窗口打开 GitHub。\n完成授权后将自动关闭窗口并继续。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _closeAndFinish(true), child: const Text('改用系统浏览器')),
        TextButton(onPressed: () => _closeAndFinish(false), child: const Text('取消')),
      ],
    );
  }
}
