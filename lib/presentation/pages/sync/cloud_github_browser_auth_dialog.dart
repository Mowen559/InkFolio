import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import 'cloud_github_login_webview_page.dart';
import 'cloud_github_native_browser.dart';

/// 统一启动 GitHub OAuth 授权：
/// - 桌面端优先使用原生 `InAppBrowser` 独立窗口（真实 Win32 焦点，不跳出浏览器），可一键切到系统浏览器轮询兜底；
/// - 移动端使用内置 `InAppWebView`。
Future<GitHubCallbackParams?> launchGitHubAuthorizationFlow(
  BuildContext context, {
  required Dio dio,
  required String serverBaseUrl,
  required String authorizationUrl,
  required String state,
  required String codeChallenge,
}) async {
  final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  if (isDesktop) {
    final popup = await CloudGitHubNativePopup.show(
      context,
      authorizationUrl: authorizationUrl,
    );
    if (!popup.useSystemBrowser || !context.mounted) return popup.params;
    return CloudGitHubBrowserAuthDialog.show(
      context,
      dio: dio,
      serverBaseUrl: serverBaseUrl,
      authorizationUrl: authorizationUrl,
      state: state,
      codeChallenge: codeChallenge,
    );
  }
  return CloudGitHubLoginWebviewPage.show(context, authorizationUrl);
}

/// 系统浏览器 GitHub 授权等待弹窗（轮询后端暂存的 `state` + `codeChallenge` 一次性结果）
class CloudGitHubBrowserAuthDialog extends StatefulWidget {
  final Dio dio;
  final String serverBaseUrl;
  final String authorizationUrl;
  final String state;
  final String codeChallenge;

  const CloudGitHubBrowserAuthDialog({
    super.key,
    required this.dio,
    required this.serverBaseUrl,
    required this.authorizationUrl,
    required this.state,
    required this.codeChallenge,
  });

  static Future<GitHubCallbackParams?> show(
    BuildContext context, {
    required Dio dio,
    required String serverBaseUrl,
    required String authorizationUrl,
    required String state,
    required String codeChallenge,
  }) {
    return showDialog<GitHubCallbackParams>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CloudGitHubBrowserAuthDialog(
        dio: dio,
        serverBaseUrl: serverBaseUrl,
        authorizationUrl: authorizationUrl,
        state: state,
        codeChallenge: codeChallenge,
      ),
    );
  }

  @override
  State<CloudGitHubBrowserAuthDialog> createState() => _CloudGitHubBrowserAuthDialogState();
}

class _CloudGitHubBrowserAuthDialogState extends State<CloudGitHubBrowserAuthDialog> {
  Timer? _pollTimer;
  bool _polling = false;
  bool _done = false;
  int _elapsedSeconds = 0;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _openBrowser();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _tick());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _openBrowser() async {
    final launched = await launchUrl(
      Uri.parse(widget.authorizationUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!launched && mounted) {
      setState(() => _hint = '未能自动拉起系统浏览器，请手动重试');
    }
  }

  Future<void> _tick() async {
    if (_polling || _done || !mounted) return;
    _elapsedSeconds += 2;
    if (_elapsedSeconds > 180) {
      _finish(const GitHubCallbackParams(error: 'timeout', errorDescription: '授权等待超时，请重试'));
      return;
    }
    _polling = true;
    try {
      final result = await CloudGitHubOAuthService.pollCallback(
        dio: widget.dio,
        serverBaseUrl: widget.serverBaseUrl,
        state: widget.state,
        codeChallenge: widget.codeChallenge,
      );
      if (result != null) _finish(result);
    } catch (_) {
      // 网络瞬断时静默重试下一轮
    } finally {
      _polling = false;
    }
  }

  void _finish(GitHubCallbackParams params) {
    if (_done) return;
    _done = true;
    _pollTimer?.cancel();
    if (mounted) Navigator.of(context).pop(params);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('在浏览器完成 GitHub 授权', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(height: 14),
            Text(
              _hint ?? '已在系统浏览器打开 GitHub 授权页。\n点击 Authorize 后本窗口会自动继续。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurface.withOpacity(0.85)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _openBrowser, child: const Text('重新打开浏览器')),
        TextButton(
          onPressed: () {
            _done = true;
            _pollTimer?.cancel();
            Navigator.of(context).pop(null);
          },
          child: const Text('取消'),
        ),
      ],
    );
  }
}
