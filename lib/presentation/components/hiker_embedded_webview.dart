import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'webview/embedded_webview_bridge.dart';
import 'webview/embedded_webview_chrome.dart';
import 'webview/embedded_webview_config.dart';

export 'webview/embedded_webview_bridge.dart';
export 'webview/embedded_webview_chrome.dart';
export 'webview/embedded_webview_config.dart';

/// 中立命名别名，供新代码逐步替代旧前缀类型名
typedef EmbeddedWebview = HikerEmbeddedWebview;

/// 全端通用内嵌 Web 容器 (EmbeddedWebview / HikerEmbeddedWebview)
///
/// 核心能力：
/// 1. 完整支持规则 `extra` 配置（自定义请求头、UA 模式、广告拦截、提前/完成脚本注入、沉浸工具栏）；
/// 2. 联合 Native 请求拦截 + XHR/Fetch Hook 的多流嗅探池，自动过滤广告与探针流并支持多源切换；
/// 3. 全量 `fy_bridge_app` / `fba` 原生桥接与去重双向 Cookie 同步（直通网络库与沙箱内存）；
/// 4. 主帧级错误隔离、动态 URL 变更热重载及零溢出自适应控制栏。
class HikerEmbeddedWebview extends StatefulWidget {
  final String url;
  final double? height;
  final String? ruleTitle;
  final Map<String, dynamic>? extra;
  final Function(String streamUrl)? onMediaDetected;
  final VoidCallback? onRefresh;
  final bool? showToolbar;

  const HikerEmbeddedWebview({
    super.key,
    required this.url,
    this.height,
    this.ruleTitle,
    this.extra,
    this.onMediaDetected,
    this.onRefresh,
    this.showToolbar,
  });

  @override
  State<HikerEmbeddedWebview> createState() => _HikerEmbeddedWebviewState();
}

class _HikerEmbeddedWebviewState extends State<HikerEmbeddedWebview> {
  InAppWebViewController? _controller;
  late EmbeddedWebviewConfig _config;
  late EmbeddedWebviewBridge _bridge;
  final SniffedMediaPool _mediaPool = SniffedMediaPool();

  double _loadProgress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _hasError = false;
  bool _hasSyncedCookie = false;
  bool _capsuleDismissed = false;
  bool _isDesktopUa = false;
  String? _customUa;
  String _pageTitle = '';
  String _currentUrl = '';
  String _errorMessage = '';
  Timer? _cookieSyncTimer;

  @override
  void initState() {
    super.initState();
    _applyConfig(resetUa: true);
    _pageTitle = widget.ruleTitle ?? '网页应用';
    _currentUrl = _config.cleanUrl;
    _bridge = EmbeddedWebviewBridge(ruleTitle: widget.ruleTitle);

    _cookieSyncTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _syncCookies();
    });
  }

  @override
  void didUpdateWidget(covariant HikerEmbeddedWebview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ruleTitle != widget.ruleTitle) {
      _bridge = EmbeddedWebviewBridge(ruleTitle: widget.ruleTitle);
    }
    final urlChanged = oldWidget.url.trim() != widget.url.trim();
    final extraChanged = !mapEquals(oldWidget.extra, widget.extra) ||
        oldWidget.showToolbar != widget.showToolbar;
    if (urlChanged || extraChanged) {
      _applyConfig(resetUa: extraChanged);
      if (urlChanged) {
        _mediaPool.clear();
        _capsuleDismissed = false;
        _hasError = false;
        _currentUrl = _config.cleanUrl;
        _controller?.loadUrl(urlRequest: _config.buildInitialRequest());
      }
    }
  }

  @override
  void dispose() {
    _cookieSyncTimer?.cancel();
    super.dispose();
  }

  void _applyConfig({required bool resetUa}) {
    _config = EmbeddedWebviewConfig.fromRaw(
      rawUrl: widget.url,
      extra: widget.extra,
      showToolbarOverride: widget.showToolbar,
    );
    if (resetUa) {
      _isDesktopUa = _config.defaultDesktopUa;
      _customUa = _config.customUa;
    }
  }

  String _effectiveUa() => _config.resolveEffectiveUa(
        isDesktopUa: _isDesktopUa,
        customUaOverride: _customUa,
      );

  Future<void> _toggleUaMode() async {
    setState(() {
      _isDesktopUa = !_isDesktopUa;
      _customUa = null;
    });
    if (_controller != null) {
      await _controller!.setSettings(
        settings: InAppWebViewSettings(userAgent: _effectiveUa()),
      );
      await _controller!.reload();
    }
  }

  Future<void> _syncCookies({WebUri? uri, bool manual = false}) async {
    final ctrl = _controller;
    if (ctrl == null) return;
    final synced = await _bridge.syncNativeCookies(ctrl, uri: uri, force: manual);
    if (!mounted) return;
    if (synced && !_hasSyncedCookie) {
      setState(() => _hasSyncedCookie = true);
    }
    if (manual) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(synced ? '已同步当前页面登录凭证 (Cookie)' : '当前页面暂无可同步的 Cookie'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _handleSniffedCandidate(String rawUrl) {
    final accepted = _mediaPool.record(rawUrl);
    if (accepted == null) return;
    if (mounted) {
      setState(() => _capsuleDismissed = false);
    }
    // 仅在启用自动起播且首条通过正片过滤的流到达时自动回调一次，防止广告或重复推入播放页
    if (_config.autoPlaySniffed &&
        !_mediaPool.autoCallbackDispatched &&
        widget.onMediaDetected != null &&
        _mediaPool.bestStream != null) {
      _mediaPool.markAutoCallbackDispatched();
      widget.onMediaDetected!(_mediaPool.bestStream!);
    }
  }

  void _handleBridgeBack(bool refresh) {
    if (refresh && widget.onRefresh != null) {
      widget.onRefresh!();
    }
    if (mounted) {
      Navigator.of(context).maybePop(refresh);
    }
  }

  Future<void> _handleRefreshWebView(String nextUrl) async {
    final ctrl = _controller;
    if (ctrl == null) return;
    if (nextUrl.startsWith('http://') || nextUrl.startsWith('https://')) {
      _mediaPool.clear();
      setState(() {
        _currentUrl = nextUrl;
        _hasError = false;
        _capsuleDismissed = false;
      });
      await ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(nextUrl)));
    } else {
      await ctrl.reload();
    }
  }

  InAppWebViewSettings _buildSettings() {
    final blockers = _config.buildContentBlockers();
    return InAppWebViewSettings(
      userAgent: _effectiveUa(),
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: true,
      domStorageEnabled: true,
      databaseEnabled: true,
      thirdPartyCookiesEnabled: true,
      useHybridComposition: true,
      hardwareAcceleration: true,
      mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
      isInspectable: kDebugMode,
      allowsInlineMediaPlayback: true,
      mediaPlaybackRequiresUserGesture: false,
      useShouldInterceptRequest: true,
      contentBlockers: blockers.isEmpty ? null : blockers,
    );
  }

  Widget _buildWebView(ThemeData theme) {
    final isLoading = _loadProgress > 0 && _loadProgress < 1.0;
    return Stack(
      children: [
        InAppWebView(
          initialUrlRequest: _config.buildInitialRequest(),
          initialSettings: _buildSettings(),
          onWebViewCreated: (controller) {
            _controller = controller;
            _bridge.registerHandlers(
              controller,
              contextProvider: () => context,
              isMounted: () => mounted,
              onSniffedMedia: _handleSniffedCandidate,
              onOpenMedia: (url) => widget.onMediaDetected?.call(url),
              onBackRequested: _handleBridgeBack,
              onRefreshWebView: _handleRefreshWebView,
            );
          },
          onLoadStart: (controller, uri) {
            if (mounted) {
              setState(() {
                _loadProgress = 0.1;
                _hasError = false;
                if (uri != null && uri.toString().isNotEmpty) {
                  _currentUrl = uri.toString();
                }
              });
            }
            EmbeddedWebviewBridge.injectInto(controller);
            EmbeddedWebviewBridge.runUserScript(controller, _config.onLoadStartJs);
          },
          onProgressChanged: (controller, progress) {
            if (mounted) setState(() => _loadProgress = progress / 100.0);
          },
          onTitleChanged: (controller, title) {
            if (mounted && title != null && title.trim().isNotEmpty) {
              setState(() => _pageTitle = title.trim());
            }
          },
          onLoadStop: (controller, uri) async {
            if (!mounted) return;
            final canBack = await controller.canGoBack();
            final canForward = await controller.canGoForward();
            if (!mounted) return;
            setState(() {
              _loadProgress = 1.0;
              _canGoBack = canBack;
              _canGoForward = canForward;
              if (uri != null && uri.toString().isNotEmpty) {
                _currentUrl = uri.toString();
              }
            });
            await EmbeddedWebviewBridge.injectInto(controller);
            await EmbeddedWebviewBridge.runUserScript(controller, _config.onLoadStopJs);
            if (uri != null) await _syncCookies(uri: uri);
          },
          shouldOverrideUrlLoading: (controller, navigationAction) async {
            final uri = navigationAction.request.url;
            if (uri != null) {
              final scheme = uri.scheme.toLowerCase();
              if (!const {'http', 'https', 'about', 'data', 'blob'}.contains(scheme)) {
                debugPrint('[EmbeddedWebview] 拦截非标准网页协议外跳: $uri');
                return NavigationActionPolicy.CANCEL;
              }
            }
            return NavigationActionPolicy.ALLOW;
          },
          onReceivedError: (controller, request, error) {
            // 仅主帧加载失败才展示全屏错误蒙层，严禁广告/子资源失败误杀正常网页
            if (request.isForMainFrame != true) return;
            if (mounted) {
              setState(() {
                _hasError = true;
                _errorMessage = error.description;
              });
            }
          },
          shouldInterceptRequest: (controller, request) async {
            _handleSniffedCandidate(request.url.toString());
            return null;
          },
          onLoadResource: (controller, resource) {
            _handleSniffedCandidate(resource.url.toString());
          },
        ),
        if (isLoading)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _loadProgress,
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
            ),
          ),
        if (!_capsuleDismissed && !_mediaPool.isEmpty)
          EmbeddedWebviewMediaCapsule(
            streams: _mediaPool.streams,
            onPlayStream: (url) => widget.onMediaDetected?.call(url),
            onDismiss: () => setState(() => _capsuleDismissed = true),
          ),
        if (_hasError)
          EmbeddedWebviewErrorOverlay(
            errorMessage: _errorMessage,
            failedUrl: _currentUrl,
            onRetry: () {
              setState(() => _hasError = false);
              _controller?.reload();
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLoading = _loadProgress > 0 && _loadProgress < 1.0;

    final body = Column(
      children: [
        if (_config.showToolbar)
          EmbeddedWebviewToolbar(
            pageTitle: _pageTitle,
            currentUrl: _currentUrl,
            isLoading: isLoading,
            canGoBack: _canGoBack,
            canGoForward: _canGoForward,
            isDesktopUa: _isDesktopUa,
            hasSyncedCookie: _hasSyncedCookie,
            onBack: () => _controller?.goBack(),
            onForward: () => _controller?.goForward(),
            onReloadOrStop: () {
              if (isLoading) {
                _controller?.stopLoading();
                setState(() => _loadProgress = 1.0);
              } else {
                setState(() => _hasError = false);
                _controller?.reload();
              }
            },
            onToggleUa: _toggleUaMode,
            onSyncCookie: () => _syncCookies(manual: true),
          ),
        Expanded(child: _buildWebView(theme)),
      ],
    );

    if (widget.height != null) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.dividerColor.withOpacity(0.12)),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      );
    }
    return body;
  }
}
