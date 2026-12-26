import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import '../../../core/network/http_client.dart';

/// 应用内 GitHub OAuth 授权 WebView 页（拦截回调并直接回传 `code` / `state`）
class CloudGitHubLoginWebviewPage extends StatefulWidget {
  final String authorizationUrl;

  const CloudGitHubLoginWebviewPage({super.key, required this.authorizationUrl});

  static Future<GitHubCallbackParams?> show(BuildContext context, String authorizationUrl) {
    return Navigator.of(context).push<GitHubCallbackParams>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CloudGitHubLoginWebviewPage(authorizationUrl: authorizationUrl),
      ),
    );
  }

  @override
  State<CloudGitHubLoginWebviewPage> createState() => _CloudGitHubLoginWebviewPageState();
}

class _CloudGitHubLoginWebviewPageState extends State<CloudGitHubLoginWebviewPage> {
  InAppWebViewController? _controller;
  double _progress = 0;
  bool _handled = false;
  bool _buttonStillDisabled = false;
  String? _loadError;

  bool _interceptIfCallback(String rawUrl) {
    if (_handled) return true;
    final parsed = CloudGitHubOAuthService.tryParseCallbackUri(rawUrl);
    if (parsed == null) return false;
    _handled = true;
    debugPrint('[GitHubAuthWebView] intercepted callback (hasCode=${parsed.hasCode}, hasError=${parsed.hasError})');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(parsed);
    });
    return true;
  }

  String _safeUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return raw;
    return '${uri.scheme}://${uri.host}${uri.path}';
  }

  Future<void> _inspectAuthorizeButton(InAppWebViewController ctrl, WebUri? url) async {
    final current = url?.toString() ?? '';
    if (!current.contains('github.com/login/oauth/authorize')) return;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted || _handled) return;
    try {
      final raw = await ctrl.evaluateJavascript(source: '''
        (function() {
          var btns = Array.prototype.slice.call(document.querySelectorAll('button[name="authorize"], .js-oauth-authorize-btn'));
          var items = btns.map(function(btn) {
            var style = window.getComputedStyle(btn);
            if (!btn.dataset.dcBound) {
              btn.dataset.dcBound = '1';
              btn.addEventListener('click', function() {
                console.log('[dc-oauth] clicked "' + (btn.textContent || '').trim() + '" value=' + btn.value + ' disabled=' + btn.disabled);
              });
              if (btn.form && !btn.form.dataset.dcBound) {
                btn.form.dataset.dcBound = '1';
                btn.form.addEventListener('submit', function() {
                  console.log('[dc-oauth] form submit -> ' + btn.form.action);
                });
              }
            }
            return {
              text: (btn.textContent || '').trim(),
              value: btn.value,
              disabled: !!btn.disabled,
              ariaDisabled: btn.getAttribute('aria-disabled'),
              opacity: style.opacity,
              pointerEvents: style.pointerEvents,
              bg: style.backgroundColor
            };
          });
          var authBtn = btns.find(function(b) { return b.value === '1'; }) || btns[btns.length - 1] || null;
          return JSON.stringify({
            hasFocus: document.hasFocus(),
            visibility: document.visibilityState,
            topSame: window.top === window.self,
            authDisabled: authBtn ? !!authBtn.disabled : null,
            buttons: items
          });
        })();
      ''');
      debugPrint('[GitHubAuthWebView] oauth page check: $raw');
      final text = raw?.toString() ?? '';
      if (mounted && text.contains('"authDisabled":true')) {
        setState(() => _buttonStillDisabled = true);
      } else if (mounted && _buttonStillDisabled) {
        setState(() => _buttonStillDisabled = false);
      }
    } catch (e) {
      debugPrint('[GitHubAuthWebView] oauth check error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('使用 GitHub 登录'),
        actions: [
          IconButton(
            tooltip: '刷新页面',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              setState(() {
                _buttonStillDisabled = false;
                _loadError = null;
              });
              _controller?.reload();
            },
          ),
          IconButton(
            tooltip: '在系统浏览器打开',
            icon: const Icon(Icons.open_in_browser_rounded),
            onPressed: () => launchUrl(
              Uri.parse(widget.authorizationUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
        bottom: _progress > 0 && _progress < 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 2,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          if (_loadError != null || _buttonStillDisabled)
            Material(
              color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadError != null
                            ? '页面资源加载异常（$_loadError），可点击右侧刷新或用系统浏览器打开'
                            : '授权按钮仍处于置灰状态，请点击空白处聚焦页面或等待 GitHub 脚本加载，也可刷新重试',
                        style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _buttonStillDisabled = false;
                          _loadError = null;
                        });
                        _controller?.reload();
                      },
                      child: const Text('刷新'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Focus(
              autofocus: true,
              child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(widget.authorizationUrl)),
              initialSettings: InAppWebViewSettings(
                userAgent: AppHttpClient.platformDefaultUa,
                javaScriptEnabled: true,
                domStorageEnabled: true,
                databaseEnabled: true,
                thirdPartyCookiesEnabled: true,
                javaScriptCanOpenWindowsAutomatically: true,
                useShouldOverrideUrlLoading: true,
                mediaPlaybackRequiresUserGesture: false,
                transparentBackground: false,
                isInspectable: true,
              ),
              onWebViewCreated: (ctrl) => _controller = ctrl,
              onProgressChanged: (_, p) {
                if (mounted) setState(() => _progress = p / 100.0);
              },
              shouldOverrideUrlLoading: (_, navAction) async {
                final raw = navAction.request.url?.toString() ?? '';
                debugPrint('[GitHubAuthWebView] nav request: ${_safeUrl(raw)}');
                if (_interceptIfCallback(raw)) {
                  return NavigationActionPolicy.CANCEL;
                }
                return NavigationActionPolicy.ALLOW;
              },
              onLoadStart: (_, url) {
                if (url != null) {
                  debugPrint('[GitHubAuthWebView] loadStart: ${_safeUrl(url.toString())}');
                  _interceptIfCallback(url.toString());
                }
              },
              onUpdateVisitedHistory: (_, url, __) {
                if (url != null) {
                  debugPrint('[GitHubAuthWebView] history: ${_safeUrl(url.toString())}');
                  _interceptIfCallback(url.toString());
                }
              },
              onLoadStop: (ctrl, url) {
                if (url != null) {
                  debugPrint('[GitHubAuthWebView] loadStop: ${_safeUrl(url.toString())}');
                  if (_interceptIfCallback(url.toString())) return;
                }
                _inspectAuthorizeButton(ctrl, url);
              },
              onReceivedError: (_, req, err) {
                debugPrint('[GitHubAuthWebView] resource error: ${req.url} -> ${err.description}');
                if (mounted && (req.isForMainFrame ?? false)) {
                  setState(() => _loadError = err.description);
                }
              },
              onConsoleMessage: (_, msg) {
                if (msg.messageLevel == ConsoleMessageLevel.ERROR || msg.message.startsWith('[dc-oauth]')) {
                  debugPrint('[GitHubAuthWebView] console(${msg.messageLevel}): ${msg.message}');
                }
              },
            ),
            ),
          ),
        ],
      ),
    );
  }
}
