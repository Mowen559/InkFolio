import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/browser/hiker_ad_blocker.dart';
import '../../core/engine/hiker_x5_event_bus.dart';
import '../../core/network/http_client.dart';
import '../../core/router/hiker_action_parser.dart';
import '../dsl/dsl_web_embed_bridge_wiring.dart';
import 'webview/embedded_webview_bridge.dart';
import 'webview/embedded_webview_chrome.dart';
import 'webview/embedded_webview_config.dart';
import 'webview/embedded_webview_content_resolver.dart';
import 'webview/embedded_webview_cookie_sync.dart';
import 'webview/embedded_webview_lazy_action_runner.dart';
import 'webview/embedded_webview_scroll_support.dart';
import 'webview/embedded_webview_sniff_hook.dart';
import 'webview/embedded_webview_tv_focus.dart';
import 'webview/webview_image_long_press_helper.dart';
import 'webview/hiker_x5_bridge_script.dart';
import 'player/immersive_back_button.dart';

export 'webview/embedded_webview_bridge.dart';
export 'webview/embedded_webview_chrome.dart';
export 'webview/embedded_webview_config.dart';
export 'webview/embedded_webview_scripts.dart';

/// 中立内嵌 WebView 别名（供非海阔命名上下文引用）
typedef EmbeddedWebview = HikerEmbeddedWebview;

/// 海阔视界原生全端内嵌 Web 容器 (HikerEmbeddedWebview)
class HikerEmbeddedWebview extends StatefulWidget {
  final String url;
  final double? height;
  final bool flushEdge;
  final String? ruleTitle;
  final Map<String, dynamic>? extra;
  final Function(String streamUrl)? onMediaDetected;
  final bool showToolbar;
  final VoidCallback? onBack;
  final void Function(bool refresh)? onBackWithRefresh;
  final void Function(String playlistJson)? onPlayVideos;

  const HikerEmbeddedWebview({
    super.key,
    required this.url,
    this.height,
    this.flushEdge = false,
    this.ruleTitle,
    this.extra,
    this.onMediaDetected,
    this.showToolbar = false,
    this.onBack,
    this.onBackWithRefresh,
    this.onPlayVideos,
  });

  @override
  State<HikerEmbeddedWebview> createState() => _HikerEmbeddedWebviewState();
}

class _HikerEmbeddedWebviewState extends State<HikerEmbeddedWebview> {
  InAppWebViewController? _webViewController;
  late EmbeddedWebviewConfig _config;
  late EmbeddedWebviewBridge _bridge;
  final SniffedMediaPool _mediaPool = SniffedMediaPool();

  double _loadProgress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _capsuleDismissed = false;
  String _pageTitle = '';
  String _currentUrl = '';
  bool _hasError = false;
  String _errorMessage = '';
  bool _isDesktopUa = false;
  bool _uaManuallyToggled = false;
  bool _hasSyncedCookie = false;
  Timer? _cookieSyncTimer;
  StreamSubscription<HikerX5Event>? _x5Sub;
  double? _dynamicHeight;
  final EmbeddedWebviewFullscreenHelper _fullscreenHelper = EmbeddedWebviewFullscreenHelper();

  @override
  void initState() {
    super.initState();
    _config = EmbeddedWebviewConfig.fromRaw(
      rawUrl: widget.url,
      extra: widget.extra,
      showToolbarOverride: widget.showToolbar || (widget.extra?['showToolbar'] == true),
    );
    _bridge = EmbeddedWebviewBridge(ruleTitle: widget.ruleTitle);
    _pageTitle = widget.ruleTitle ?? '网页应用';
    _currentUrl = _config.cleanUrl;
    _dynamicHeight = widget.height;
    _isDesktopUa = _config.defaultDesktopUa;
    unawaited(HikerAdBlocker.instance.ensureLoaded());
    EmbeddedWebviewContentResolver.ensureX5SyncBridgeRegistered();

    _x5Sub = HikerX5EventBus.instance.stream.listen(_onX5Event);
    _cookieSyncTimer = Timer.periodic(const Duration(milliseconds: 2000), (_) {
      _syncNativeCookies();
    });
  }

  @override
  void dispose() {
    _webViewController = null;
    _x5Sub?.cancel();
    _cookieSyncTimer?.cancel();
    _fullscreenHelper.restoreOnDispose();
    super.dispose();
  }

  void _onX5Event(HikerX5Event event) {
    if (!mounted) return;
    if (event.ruleTitle != null && widget.ruleTitle != null && event.ruleTitle != widget.ruleTitle) {
      return;
    }
    if (event.kind == HikerX5EventKind.refreshUrl && event.payload.trim().isNotEmpty) {
      EmbeddedWebviewLazyActionRunner.applyRefreshUrlPayload(_webViewController, event.payload);
    } else if (event.kind == HikerX5EventKind.refreshDesc) {
      final parsedHeight = EmbeddedWebviewContentResolver.parseX5DescHeight(event.payload);
      if (parsedHeight != null) setState(() => _dynamicHeight = parsedHeight);
    }
  }

  String _resolveEffectiveUa() {
    if (!_uaManuallyToggled && _config.customUa != null && _config.customUa!.isNotEmpty) {
      return _config.customUa!;
    }
    return _isDesktopUa ? AppHttpClient.defaultDesktopUa : AppHttpClient.defaultUa;
  }

  bool get _useOnLoadResource => DslWebEmbedBridgeWiring.shouldUseOnLoadResource(
        hasMediaListener: widget.onMediaDetected != null,
        debugCaptureEnabled: false,
      );

  bool get _shouldInterceptRequests =>
      !Platform.isWindows &&
      (HikerAdBlocker.instance.hasActiveRules || widget.onMediaDetected != null || widget.extra?['sniffMedia'] == true);

  InAppWebViewSettings _buildSettings({required bool isCompactCard}) => InAppWebViewSettings(
        userAgent: _resolveEffectiveUa(),
        javaScriptEnabled: true, javaScriptCanOpenWindowsAutomatically: true, supportMultipleWindows: true,
        useHybridComposition: DslWebEmbedBridgeWiring.shouldUseHybridComposition(),
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW, isInspectable: kDebugMode,
        allowsInlineMediaPlayback: true, mediaPlaybackRequiresUserGesture: false,
        disableVerticalScroll: isCompactCard, disableHorizontalScroll: false,
        verticalScrollBarEnabled: false, horizontalScrollBarEnabled: false, transparentBackground: true,
        allowFileAccessFromFileURLs: true, allowUniversalAccessFromFileURLs: true,
        useShouldInterceptRequest: _shouldInterceptRequests, useOnLoadResource: _useOnLoadResource,
        contentBlockers: _config.buildContentBlockers(),
      );

  Future<void> _toggleUaMode() async {
    setState(() {
      _isDesktopUa = !_isDesktopUa;
      _uaManuallyToggled = true;
    });
    if (_webViewController != null) {
      final isCompact = EmbeddedWebviewScrollSupport.isCompactCardHeight(_dynamicHeight ?? widget.height);
      await _webViewController!.setSettings(settings: _buildSettings(isCompactCard: isCompact));
      _webViewController!.reload();
    }
  }

  void _dispatchBack(bool refresh) {
    if (widget.onBackWithRefresh != null) {
      widget.onBackWithRefresh!(refresh);
    } else if (widget.onBack != null) {
      widget.onBack!();
    } else if (mounted) {
      Navigator.of(context).maybePop(refresh);
    }
  }

  Future<void> _syncNativeCookies([WebUri? uri, bool showFeedback = false]) async {
    final controller = _webViewController;
    if (controller == null || !mounted) return;
    final synced = await EmbeddedWebviewCookieSync.syncFromController(
      controller: controller,
      effectiveUa: _resolveEffectiveUa(),
      uri: uri,
      ruleTitle: widget.ruleTitle,
      bridge: _bridge,
      forcePersist: showFeedback,
    );
    if (!mounted) return;
    if (synced && !_hasSyncedCookie) {
      setState(() => _hasSyncedCookie = true);
    }
    if (showFeedback && mounted) {
      final host = (uri ?? await controller.getUrl())?.host ?? '当前站点';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(synced ? '已同步 $host 登录凭证' : '当前页面暂无可同步的 Cookie'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  bool _isMediaStream(String url) => HikerActionParser.parseMediaNavigation(url) != null;

  void _onMediaFound(String mediaUrl) {
    final added = _mediaPool.record(mediaUrl);
    if (added != null && mounted) {
      setState(() => _capsuleDismissed = false);
    }
  }

  Future<void> _injectBridge(InAppWebViewController controller) async {
    if (!mounted) return;
    try {
      await controller.evaluateJavascript(
        source: HikerX5BridgeScript.buildBridgeEnvironmentScript(widget.url, ruleTitle: widget.ruleTitle),
      );
      if (!mounted) return;
      final isCompact = EmbeddedWebviewScrollSupport.isCompactCardHeight(_dynamicHeight ?? widget.height);
      if (EmbeddedWebviewScrollSupport.shouldInjectDesktopTouchDrag(isCompactCard: isCompact)) {
        await controller.evaluateJavascript(source: EmbeddedWebviewScrollSupport.desktopTouchDragScript);
        if (!mounted) return;
      }
      await controller.evaluateJavascript(source: EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs);
      if (!mounted) return;
      await EmbeddedWebviewBridge.injectInto(controller);
    } catch (e) {
      debugPrint('[HikerEmbeddedWebview] bridge inject error: $e');
    }
  }

  void _registerAllHandlers(InAppWebViewController controller) {
    _bridge.registerHandlers(
      controller,
      contextProvider: () => context,
      isMounted: () => mounted,
      onSniffedMedia: _onMediaFound,
      onOpenMedia: (url) => widget.onMediaDetected?.call(url),
      onBackRequested: _dispatchBack,
      onRefreshWebView: (nextUrl) async {
        HikerX5EventBus.instance.emitRefreshUrl(nextUrl, ruleTitle: widget.ruleTitle);
      },
      onEvalPrivateJs: (code) => EmbeddedWebviewContentResolver.evaluateFbaLazyRule(
        code,
        currentUrl: widget.url,
        ruleTitle: widget.ruleTitle,
        onBackRequested: _dispatchBack,
      ),
    );

    EmbeddedWebviewContentResolver.registerX5ExtraHandlers(
      controller,
      contextProvider: () => context,
      isMounted: () => mounted,
      currentUrl: widget.url,
      ruleTitle: widget.ruleTitle,
      onPlayVideos: widget.onPlayVideos,
      onBackRequested: _dispatchBack,
    );
    EmbeddedWebviewContentResolver.registerUnifiedMediaSniffHandler(
      controller,
      onDetected: (url, _, __) => _onMediaFound(url),
    );
  }

  Future<void> _handleOnLoadStop(InAppWebViewController controller, WebUri? uri) async {
    if (!mounted) return;
    final canBack = await controller.canGoBack();
    final canForward = await controller.canGoForward();
    if (!mounted) return;
    setState(() {
      _loadProgress = 1.0;
      _canGoBack = canBack;
      _canGoForward = canForward;
      if (uri != null) _currentUrl = uri.toString();
    });

    await _injectBridge(controller);
    if (!mounted) return;

    try {
      final isCard = EmbeddedWebviewScrollSupport.isCompactCardHeight(_dynamicHeight ?? widget.height);
      await controller.evaluateJavascript(source: HikerX5BridgeScript.onLoadStopSetupScript(isCard));
      if (!mounted) return;
      final hasExplicitFixedHeight = widget.height != null && widget.height! > 0;
      if (isCard && !hasExplicitFixedHeight) {
        final dynamic actualHeight = await controller.evaluateJavascript(
          source: HikerX5BridgeScript.scrollHeightProbeScript,
        );
        if (!mounted) return;
        if (actualHeight is num && actualHeight > 0) {
          final targetHeight = actualHeight.toDouble();
          final curHeight = _dynamicHeight ?? widget.height ?? 0;
          if (targetHeight > curHeight && targetHeight <= 600 && mounted) {
            setState(() => _dynamicHeight = targetHeight);
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;
    if (uri != null) await _syncNativeCookies(uri);
    if (!mounted) return;

    final extraJs = widget.extra?['js']?.toString();
    if (extraJs != null && extraJs.isNotEmpty) {
      try {
        await controller.evaluateJavascript(source: HikerX5BridgeScript.wrapExtraJs(extraJs));
      } catch (e) {
        debugPrint('[HikerEmbeddedWebview] extra.js 注入执行异常: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = EmbeddedWebviewContentResolver.resolveInitialSource(
      widget.url,
      widget.extra,
      headers: _config.headers,
    );
    if (!source.shouldRender) return const SizedBox.shrink();
    final effectiveHeight = _dynamicHeight ?? widget.height;
    final isCompactCard = EmbeddedWebviewScrollSupport.isCompactCardHeight(effectiveHeight);

    final useIntercept = _shouldInterceptRequests;
    final useLoadResource = _useOnLoadResource;
    final webContent = ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: Stack(
        children: [
          InAppWebView(
          gestureRecognizers: EmbeddedWebviewScrollSupport.buildGestureRecognizers(
            isCompactCard: isCompactCard,
          ),
          initialData: source.initialData,
          initialUrlRequest: source.initialUrlRequest,
          initialUserScripts: HikerX5BridgeScript.buildInitialUserScripts(
            rawUrl: widget.url,
            extra: widget.extra,
            isCompactCard: isCompactCard,
            ruleTitle: widget.ruleTitle,
          ),
          initialSettings: _buildSettings(isCompactCard: isCompactCard),
          onConsoleMessage: (_, msg) => debugPrint('[HikerWebviewConsole][${msg.messageLevel}] ${msg.message}'),
          onWebViewCreated: (controller) {
            _webViewController = controller;
            _registerAllHandlers(controller);
          },
          onLoadStart: (controller, uri) {
            if (mounted) {
              setState(() {
                _loadProgress = 0.1;
                _hasError = false;
                if (uri != null) _currentUrl = uri.toString();
              });
            }
            _injectBridge(controller);
          },
          onProgressChanged: (_, progress) {
            if (mounted) setState(() => _loadProgress = progress / 100.0);
          },
          onTitleChanged: (_, title) {
            if (mounted && title != null && title.isNotEmpty) setState(() => _pageTitle = title);
          },
          onLoadStop: _handleOnLoadStop,
          onEnterFullscreen: (_) => _fullscreenHelper.handleEnterFullscreen(() {
            if (mounted) setState(() {});
          }),
          onExitFullscreen: (_) => _fullscreenHelper.handleExitFullscreen(() {
            if (mounted) setState(() {});
          }),
          shouldOverrideUrlLoading: (controller, navAction) async =>
              EmbeddedWebviewContentResolver.handleOverrideUrlLoading(
            navAction.request.url,
            currentUrl: widget.url,
            ruleTitle: widget.ruleTitle,
            context: context,
            controller: controller,
            onBackRequested: _dispatchBack,
          ),
          onCreateWindow: (controller, action) =>
              EmbeddedWebviewContentResolver.handleCreateWindow(
            controller,
            action,
            currentUrl: widget.url,
            ruleTitle: widget.ruleTitle,
            context: context,
            onBackRequested: _dispatchBack,
          ),
          onReceivedError: (_, request, error) {
            if (request.isForMainFrame != true) return;
            debugPrint('[HikerEmbeddedWebview] mainFrameError url=${request.url} desc=${error.description}');
            if (EmbeddedWebviewContentResolver.shouldIgnoreMainFrameError(error.description)) return;
            if (mounted) {
              setState(() {
                _hasError = true;
                _errorMessage = error.description;
              });
            }
          },
          shouldInterceptRequest: (_, request) async {
            if (!useIntercept) return null;
            final reqUrl = request.url.toString();
            if (HikerAdBlocker.instance.shouldBlock(reqUrl)) {
              return WebResourceResponse(contentType: 'text/plain', data: Uint8List(0), statusCode: 204, reasonPhrase: 'Blocked');
            }
            if (_isMediaStream(reqUrl)) _onMediaFound(reqUrl);
            return null;
          },
          onLoadResource: !useLoadResource
              ? null
              : (_, resource) {
                  final resUrl = resource.url.toString();
                  if (_isMediaStream(resUrl)) _onMediaFound(resUrl);
                },
          onLongPressHitTestResult: (ctrl, hit) =>
              WebviewImageLongPressHelper.handleHitTest(context, ctrl, hit),
        ),
        if (_config.showProgress)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: (_loadProgress > 0 && _loadProgress < 1.0 && !_hasError) ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: LinearProgressIndicator(
                  value: _loadProgress.clamp(0.05, 1.0),
                  minHeight: 2.5,
                  backgroundColor: Colors.transparent,
                  valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
                ),
              ),
            ),
          ),
        if (!_capsuleDismissed && _mediaPool.streams.isNotEmpty)
          EmbeddedWebviewMediaCapsule(
            streams: _mediaPool.streams,
            onPlayStream: (u) => widget.onMediaDetected?.call(u),
            onDismiss: () => setState(() => _capsuleDismissed = true),
          ),
        if (_hasError)
          EmbeddedWebviewErrorOverlay(errorMessage: _errorMessage, failedUrl: _currentUrl, onRetry: () => _webViewController?.reload()),
        ],
      ),
    );

    final toolbar = EmbeddedWebviewToolbar(
      pageTitle: _pageTitle,
      currentUrl: _currentUrl,
      isLoading: _loadProgress < 1.0,
      canGoBack: _canGoBack,
      canGoForward: _canGoForward,
      isDesktopUa: _isDesktopUa,
      hasSyncedCookie: _hasSyncedCookie,
      onBack: () => _webViewController?.goBack(),
      onForward: () => _webViewController?.goForward(),
      onReloadOrStop: () => _loadProgress < 1.0 ? _webViewController?.stopLoading() : _webViewController?.reload(),
      onToggleUa: _toggleUaMode,
      onSyncCookie: () => _syncNativeCookies(null, true),
    );

    final shouldShowToolbar = _config.showToolbar && !_fullscreenHelper.isHtmlFullscreen;
    final layeredWeb = ImmersiveBackButton.wrapWithFloatingBack(
      enabled: !shouldShowToolbar && effectiveHeight == null && widget.onBack != null,
      onTap: widget.onBack,
      child: webContent,
    );
    final content = shouldShowToolbar
        ? Column(children: [toolbar, Expanded(child: layeredWeb)])
        : layeredWeb;

    if (effectiveHeight != null && !_fullscreenHelper.isHtmlFullscreen) {
      return effectiveHeight <= 0
          ? const SizedBox.shrink()
          : EmbeddedWebviewTvFocusFrame(
              height: effectiveHeight, flushEdge: widget.flushEdge, controller: _webViewController, child: content);
    }
    return EmbeddedWebviewContentResolver.wrapCanBackPopScope(
      canBackEnabled: _config.canBack,
      webCanGoBack: _canGoBack,
      controller: _webViewController,
      child: EmbeddedWebviewFullscreenHelper.wrapStandaloneFocus(
          controller: _webViewController, canGoBack: _canGoBack, child: content),
    );
  }
}
