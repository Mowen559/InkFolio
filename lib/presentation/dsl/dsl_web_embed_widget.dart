import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/auth/oidc_webview_bridge.dart';
import '../../core/browser/hiker_ad_blocker.dart';
import '../../core/browser/webview_scroll_support.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../core/kernel/browser_debug_bridge.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/browser/quark_browser_shell.dart';
import '../components/webview/embedded_webview_bridge.dart';
import '../components/webview/embedded_webview_config.dart';
import '../components/webview/embedded_webview_content_resolver.dart';
import '../components/webview/embedded_webview_cookie_sync.dart';
import '../components/webview/embedded_webview_sniff_hook.dart';
import '../components/webview/webview_image_long_press_helper.dart';
import 'dsl_web_debug_attach.dart';
import 'dsl_web_embed_bridge_wiring.dart';
import 'dsl_web_media_launcher.dart';
import 'dsl_web_tab_pool_widget.dart';

typedef DslWebEventEmitter = void Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? event,
});

typedef DslWebViewTestBuilder = Widget Function(
  BuildContext context, {
  required String nodeId,
  required String initialUrl,
  required String uaMode,
  required DslWebEmbedHandle handle,
  required void Function(String url) emitUrlChange,
  required void Function(String title) emitTitleChange,
  required void Function(int progress) emitProgress,
  required void Function(bool canGoBack, bool canGoForward) emitNavigationChange,
  required void Function(String url) emitNewTab,
  required void Function(String message, int? code) emitError,
});

/// 受控 DSL WebEmbed 容器：提供真实 InAppWebView 渲染、事件桥接与单页隔离控制器注册
class DslWebEmbedWidget extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslWebEmbedRegistry? registry;
  final DslWebEventEmitter onEmitEvent;
  final String? tabId;
  final bool isTabActive;
  final bool tabMuted;
  final bool lightweight;
  final bool enableMediaSniff;
  final bool showProgress;

  @visibleForTesting
  static DslWebViewTestBuilder? debugWebViewBuilder;

  @visibleForTesting
  static void Function(String targetKey, String action, dynamic value)? debugCommandObserver;

  const DslWebEmbedWidget({
    super.key,
    required this.node,
    required this.props,
    required this.onEmitEvent,
    this.registry,
    this.tabId,
    this.isTabActive = true,
    this.tabMuted = false,
    this.lightweight = false,
    this.enableMediaSniff = false,
    this.showProgress = true,
  });

  @override
  State<DslWebEmbedWidget> createState() => _DslWebEmbedWidgetState();
}

class _DslWebEmbedWidgetState extends State<DslWebEmbedWidget> implements DslWebEmbedHandle {
  final EmbeddedWebviewBridge _bridge = EmbeddedWebviewBridge();
  final DslWebDebugAttach _debugAttach = DslWebDebugAttach();
  InAppWebViewController? _controller;
  String _activeUrl = '';
  String _lastRequestedPropUrl = '';
  String _uaMode = 'desktop';
  final ValueNotifier<({bool loading, int progress})> _progressNotifier =
      ValueNotifier<({bool loading, int progress})>((loading: false, progress: 0));
  bool _blocked = false, _muted = false, _canGoBack = false, _disposed = false;
  String? _errorMsg;

  String get _slotKey => widget.tabId != null && widget.tabId!.isNotEmpty ? '${widget.node.id}::${widget.tabId}' : widget.node.id;

  void _registerInto(DslWebEmbedRegistry? reg) {
    if (reg == null) return;
    reg.register(_slotKey, this);
    if (widget.tabId != null && widget.isTabActive) reg.register(widget.node.id, this);
  }

  void _unregisterFrom(DslWebEmbedRegistry? reg, String prevNodeId, String? prevTabId) {
    if (reg == null) return;
    final prevSlot = prevTabId != null && prevTabId.isNotEmpty ? '$prevNodeId::$prevTabId' : prevNodeId;
    reg.unregister(prevSlot, this);
    if (prevTabId != null) reg.unregister(prevNodeId, this);
  }

  bool get _usesQuarkChrome => widget.tabId == null && '${widget.props['chrome'] ?? ''}'.trim().toLowerCase() == 'quark';
  bool get _delegatesToPool => widget.tabId == null && widget.props['tabs'] is List && (widget.props['tabs'] as List).isNotEmpty;

  @override
  void initState() {
    super.initState();
    _muted = widget.tabMuted;
    if (_usesQuarkChrome || _delegatesToPool) return;
    _uaMode = widget.props['ua']?.toString().trim().isNotEmpty == true ? widget.props['ua'].toString().trim() : 'desktop';
    _syncPropUrl(widget.props['url']?.toString() ?? '', initial: true);
    _registerInto(widget.registry);
    unawaited(HikerAdBlocker.instance.ensureLoaded().then((_) {
      if (_disposed || !mounted || !HikerAdBlocker.instance.hasActiveRules) return;
      if (_shouldInterceptRequests(adBlockRules: true)) {
        unawaited(_controller?.setSettings(settings: _buildFullSettings(useShouldInterceptOverride: true)));
        setState(() {});
      }
    }));
  }

  bool get _hasMediaListener => widget.node.events['onMediaDetected']?.isNotEmpty == true;
  bool get _allowNewTabs => widget.props['allowNewTabs'] != false;
  bool get _useOnLoadResource => DslWebEmbedBridgeWiring.shouldUseOnLoadResource(
        hasMediaListener: _hasMediaListener,
        debugCaptureEnabled: BrowserDebugBridge.instance.captureEnabled,
      );
  bool _shouldInterceptRequests({bool? adBlockRules}) => DslWebEmbedBridgeWiring.shouldUseInterceptRequest(
        lightweight: widget.lightweight, hasMediaListener: _hasMediaListener,
        hasAdBlockRules: adBlockRules ?? HikerAdBlocker.instance.hasActiveRules,
        sniffOnlyNonBlocking: widget.enableMediaSniff,
      );
  EmbeddedWebviewConfig _buildConfig({String? uaOverride}) => EmbeddedWebviewConfig.fromRaw(
        rawUrl: _activeUrl,
        extra: {
          'ua': uaOverride ?? _uaMode,
          if (widget.props['blockRules'] is List) 'blockRules': widget.props['blockRules'],
        },
      );
  InAppWebViewSettings _buildFullSettings({String? uaOverride, bool? useShouldInterceptOverride}) =>
      DslWebEmbedBridgeWiring.buildSettings(
        cfg: _buildConfig(uaOverride: uaOverride), allowNewTabs: _allowNewTabs,
        useShouldInterceptRequest: useShouldInterceptOverride ?? _shouldInterceptRequests(), useOnLoadResource: _useOnLoadResource,
      );

  @override
  void didUpdateWidget(covariant DslWebEmbedWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_usesQuarkChrome || _delegatesToPool) return;
    if (oldWidget.registry != widget.registry || oldWidget.node.id != widget.node.id ||
        oldWidget.tabId != widget.tabId || oldWidget.isTabActive != widget.isTabActive) {
      _unregisterFrom(oldWidget.registry, oldWidget.node.id, oldWidget.tabId);
      _registerInto(widget.registry);
    }
    if (oldWidget.tabMuted != widget.tabMuted) {
      unawaited(setMuted(widget.tabMuted));
    }
    final nextUa = widget.props['ua']?.toString().trim() ?? '';
    if (nextUa.isNotEmpty && nextUa != _uaMode && nextUa != (oldWidget.props['ua']?.toString().trim() ?? '')) {
      setUa(nextUa);
    }
    _syncPropUrl(widget.props['url']?.toString() ?? '', initial: false);
  }

  @override
  void dispose() {
    _disposed = true;
    _debugAttach.detach();
    if (!_usesQuarkChrome && !_delegatesToPool) {
      _unregisterFrom(widget.registry, widget.node.id, widget.tabId);
      _controller = null;
    }
    _progressNotifier.dispose();
    super.dispose();
  }

  void _syncPropUrl(String rawUrl, {required bool initial}) {
    final normalized = normalizeDslWebUrl(rawUrl, searchTemplate: widget.props['searchTemplate']?.toString());
    if (normalized.blocked) {
      _blocked = true;
      _errorMsg = normalized.reason;
      if (!initial && mounted) setState(() {});
      return;
    }
    final resolved = normalized.url ?? '';
    if (resolved == _lastRequestedPropUrl) return;
    _lastRequestedPropUrl = resolved;
    _blocked = false;
    _errorMsg = null;
    if (resolved.isEmpty) return;
    if (initial) {
      _activeUrl = resolved;
      return;
    }
    if (resolved != _activeUrl) {
      loadUrl(resolved);
    }
  }

  void _emit(String eventName, Map<String, dynamic> payload) {
    final acts = widget.node.events[eventName];
    if (acts != null && acts.isNotEmpty && mounted) {
      widget.onEmitEvent(acts, event: {
        ...payload,
        if (widget.tabId != null && widget.tabId!.isNotEmpty) 'tabId': widget.tabId,
      });
    }
  }

  Future<void> _syncNavState(InAppWebViewController? ctrl) async {
    if (ctrl == null || !mounted) return;
    try {
      final back = await ctrl.canGoBack();
      final forward = await ctrl.canGoForward();
      if (!mounted) return;
      if (_canGoBack != back) setState(() => _canGoBack = back);
      _emit('onNavigationChange', {'canGoBack': back, 'canGoForward': forward});
    } catch (_) {}
  }

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    final next = url.trim();
    if (next.isEmpty) return;
    if (mounted) { setState(() { _activeUrl = next; _blocked = false; _errorMsg = null; }); } else { _activeUrl = next; }
    if (_controller != null) await _controller!.loadUrl(urlRequest: URLRequest(url: WebUri(next), headers: headers));
  }

  @override
  Future<void> goBack() async { final c = _controller; if (c != null && await c.canGoBack()) await c.goBack(); }

  @override
  Future<void> goForward() async { final c = _controller; if (c != null && await c.canGoForward()) await c.goForward(); }

  @override
  Future<void> reload() async => _controller?.reload();

  @override
  Future<void> stopLoading() async => _controller?.stopLoading();

  @override
  Future<void> setUa(String ua) async {
    if (mounted) setState(() => _uaMode = ua);
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'setUa', ua);
    final ctrl = _controller;
    if (ctrl == null) return;
    await ctrl.setSettings(settings: _buildFullSettings(uaOverride: ua));
    await ctrl.reload();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _muted = muted;
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'setMuted', muted);
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.evaluateJavascript(
        source: EmbeddedWebviewSniffHook.buildSetTabMutedJs(muted, pauseInactive: muted),
      );
    } catch (_) {}
  }

  @override
  Future<void> clearSiteData({String? url}) async {
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'clearSiteData', url ?? _activeUrl);
    await EmbeddedWebviewCookieSync.clearSiteData(controller: _controller, url: url ?? _activeUrl);
    await _controller?.reload();
  }

  @override
  Future<void> syncCookie({String? url}) async {
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'syncCookie', url ?? _activeUrl);
    final ctrl = _controller;
    if (ctrl == null) return;
    final cfg = EmbeddedWebviewConfig.fromRaw(rawUrl: _activeUrl, extra: {'ua': _uaMode});
    await EmbeddedWebviewCookieSync.syncFromController(
      controller: ctrl, effectiveUa: cfg.resolveEffectiveUa(isDesktopUa: cfg.defaultDesktopUa),
      uri: url != null && url.isNotEmpty ? WebUri(url) : null, ruleTitle: 'dsl_browser', bridge: _bridge, forcePersist: true,
    );
  }

  @override
  Future<void> openMedia({
    required String url,
    Map<String, String> headers = const {},
    String title = '',
  }) async {
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'openMedia', url);
    if (!mounted) return;
    await DslWebMediaLauncher.openDetectedMedia(
      context,
      url: url,
      headers: headers,
      title: title.isNotEmpty ? title : '网页媒体',
    );
  }

  @override
  Future<void> closeTab({String? tabId}) async {
    DslWebEmbedWidget.debugCommandObserver?.call(_slotKey, 'closeTab', tabId ?? widget.tabId ?? '');
  }

  @override
  Widget build(BuildContext context) {
    if (_usesQuarkChrome) return QuarkBrowserShell(node: widget.node, props: widget.props, registry: widget.registry, onEmitEvent: widget.onEmitEvent);
    if (_delegatesToPool) return DslWebTabPoolWidget(node: widget.node, props: widget.props, registry: widget.registry, onEmitEvent: widget.onEmitEvent);
    final theme = Theme.of(context);
    final emptyText = widget.props['emptyText']?.toString().trim().isNotEmpty == true
        ? widget.props['emptyText'].toString().trim()
        : '输入网址开始浏览';
    final minH = double.tryParse('${widget.props['minHeight'] ?? 320}') ?? 320;
    final testBuilder = DslWebEmbedWidget.debugWebViewBuilder;
    if (testBuilder != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: minH),
        child: testBuilder(
          context,
          nodeId: widget.node.id, initialUrl: _activeUrl, uaMode: _uaMode, handle: this,
          emitUrlChange: (u) { _activeUrl = u; _emit('onUrlChange', {'url': u}); },
          emitTitleChange: (t) => _emit('onTitleChange', {'title': t}),
          emitProgress: (p) => _emit('onProgress', {'progress': p, 'loading': p < 100}),
          emitNavigationChange: (b, f) => _emit('onNavigationChange', {'canGoBack': b, 'canGoForward': f}),
          emitNewTab: (u) => _emit('onNewTab', {'url': u}),
          emitError: (m, c) => _emit('onError', {'message': m, 'code': c}),
        ),
      );
    }

    if (_blocked || (_activeUrl.isEmpty && _errorMsg != null)) {
      return DslWebEmbedBridgeWiring.buildMessageBox(theme, icon: Icons.gpp_bad_outlined, message: _errorMsg ?? '已阻止不安全网址', minHeight: minH);
    }
    if (_activeUrl.isEmpty) {
      return DslWebEmbedBridgeWiring.buildMessageBox(theme, icon: Icons.public_outlined, message: emptyText, minHeight: minH);
    }
    final cfg = _buildConfig(), lightweight = widget.lightweight, hasMediaListener = _hasMediaListener;
    final shouldIntercept = _shouldInterceptRequests(), useOnLoadResource = _useOnLoadResource;

    return EmbeddedWebviewContentResolver.wrapCanBackPopScope(
      canBackEnabled: widget.isTabActive,
      webCanGoBack: _canGoBack,
      controller: _controller,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minH),
        child: Stack(
        fit: StackFit.expand,
        children: [
          InAppWebView(
            key: ValueKey('dsl_web_$_slotKey'),
            gestureRecognizers: WebviewScrollSupport.buildGestureRecognizers(isCompactCard: false),
            initialUrlRequest: URLRequest(url: WebUri(_activeUrl)),
            initialUserScripts: lightweight ? (widget.enableMediaSniff ? DslWebEmbedBridgeWiring.buildSniffOnlyUserScripts() : null) : DslWebEmbedBridgeWiring.buildUserScripts(_activeUrl),
            initialSettings: _buildFullSettings(useShouldInterceptOverride: shouldIntercept),
            onWebViewCreated: (ctrl) {
              if (_disposed || !mounted) return;
              _controller = ctrl; _debugAttach.attach(ctrl, url: _activeUrl);
              if (!lightweight) {
                DslWebEmbedBridgeWiring.registerAllHandlers(
                  controller: ctrl, bridge: _bridge, contextProvider: () => context,
                  isMounted: () => mounted && !_disposed, currentUrlProvider: () => _activeUrl,
                  onMediaDetected: (u, mt, hdr) => _emit('onMediaDetected', {'url': u, 'mediaType': mt, 'headers': hdr}),
                  onOpenMedia: (u) => unawaited(openMedia(url: u)), onLoadNextUrl: (u) => loadUrl(u),
                );
              } else if (widget.enableMediaSniff) {
                DslWebEmbedBridgeWiring.registerSniffOnlyHandler(
                  controller: ctrl,
                  onMediaDetected: (u, mt, hdr) => _emit('onMediaDetected', {'url': u, 'mediaType': mt, 'headers': hdr}),
                );
              }
            },
            onLoadStart: (ctrl, uri) {
              if (_disposed || !mounted) return;
              final next = uri?.toString() ?? '';
              if (next.isNotEmpty) { _activeUrl = next; _emit('onUrlChange', {'url': next}); }
              _progressNotifier.value = (loading: true, progress: 10);
              if (_errorMsg != null) setState(() => _errorMsg = null);
              _emit('onProgress', {'progress': 10, 'loading': true});
              _debugAttach.onPageEvent(ctrl, url: _activeUrl, injectIfEnabled: true);
              if (!lightweight) { unawaited(DslWebEmbedBridgeWiring.injectRuntimeScripts(controller: ctrl, currentUrl: _activeUrl, muted: _muted)); }
              else if (widget.enableMediaSniff) { unawaited(DslWebEmbedBridgeWiring.injectSniffOnlyScript(controller: ctrl, currentUrl: _activeUrl)); }
              _syncNavState(ctrl);
            },
            onProgressChanged: (_, p) {
              if (_disposed || !mounted) return;
              _progressNotifier.value = (loading: p < 100, progress: p);
              _emit('onProgress', {'progress': p, 'loading': p < 100});
            },
            onTitleChanged: (ctrl, title) {
              if (_disposed || !mounted) return;
              final t = title?.trim() ?? '';
              if (t.isNotEmpty) { _emit('onTitleChange', {'title': t}); _debugAttach.onPageEvent(ctrl, title: t); }
            },
            onConsoleMessage: (_, msg) => _debugAttach.onConsoleMessage(msg),
            onLoadStop: (ctrl, uri) {
              if (_disposed || !mounted) return;
              final next = uri?.toString() ?? '';
              if (next.isNotEmpty) { _activeUrl = next; _emit('onUrlChange', {'url': next}); }
              _progressNotifier.value = (loading: false, progress: 100);
              _emit('onProgress', {'progress': 100, 'loading': false});
              _debugAttach.onPageEvent(ctrl, url: _activeUrl, injectIfEnabled: true);
              if (!lightweight) {
                unawaited(DslWebEmbedBridgeWiring.injectRuntimeScripts(controller: ctrl, currentUrl: _activeUrl, muted: _muted));
                unawaited(OidcWebviewBridge.instance.syncSessionCookie(hasActiveWebView: true));
                unawaited(EmbeddedWebviewCookieSync.syncFromController(
                  controller: ctrl, effectiveUa: cfg.resolveEffectiveUa(isDesktopUa: cfg.defaultDesktopUa),
                  uri: uri, ruleTitle: 'dsl_browser', bridge: _bridge,
                ));
              } else if (widget.enableMediaSniff) {
                unawaited(DslWebEmbedBridgeWiring.injectSniffOnlyScript(controller: ctrl, currentUrl: _activeUrl));
              }
              _syncNavState(ctrl);
            },
            onUpdateVisitedHistory: (ctrl, uri, _) {
              final next = uri?.toString() ?? '';
              if (next.isNotEmpty && next != _activeUrl) {
                _activeUrl = next;
                _emit('onUrlChange', {'url': next});
              }
              _syncNavState(ctrl);
            },
            onLongPressHitTestResult: (ctrl, hit) => WebviewImageLongPressHelper.handleHitTest(context, ctrl, hit),
            onDownloadStartRequest: (_, req) {
              _emit('onDownloadRequest', {
                'url': req.url.toString(),
                'filename': req.suggestedFilename ?? '',
                'mimeType': req.mimeType ?? '',
                'contentLength': req.contentLength,
              });
            },
            onCreateWindow: (ctrl, req) async {
              final target = req.request.url?.toString() ?? '';
              final norm = normalizeDslWebUrl(target);
              if (norm.blocked || (norm.url?.isEmpty ?? true)) return false;
              final onNewTab = widget.node.events['onNewTab'];
              if (_allowNewTabs && onNewTab != null && onNewTab.isNotEmpty) {
                _emit('onNewTab', {'url': norm.url!});
              } else {
                await loadUrl(norm.url!);
              }
              return false;
            },
            shouldOverrideUrlLoading: (_, navAction) async => EmbeddedWebviewContentResolver.handleOverrideUrlLoading(
              navAction.request.url,
              currentUrl: _activeUrl,
              context: context,
              controller: _controller,
              onBackRequested: (_) => unawaited(goBack()),
            ),
            shouldInterceptRequest: (_, req) async {
              if (!shouldIntercept) return null;
              final reqUrl = req.url.toString();
              if (HikerAdBlocker.instance.shouldBlock(reqUrl)) {
                return WebResourceResponse(contentType: 'text/plain', data: Uint8List(0), statusCode: 204, reasonPhrase: 'Blocked');
              }
              if (hasMediaListener) {
                DslWebEmbedBridgeWiring.checkAndReportUrlIfMedia(
                  reqUrl,
                  (u, mt, hdr) => _emit('onMediaDetected', {'url': u, 'mediaType': mt, 'headers': hdr}),
                  pageUrl: _activeUrl,
                );
              }
              return null;
            },
            onLoadResource: !useOnLoadResource ? null : (_, resource) {
              _debugAttach.onLoadResource(resource);
              if (!hasMediaListener) return;
              DslWebEmbedBridgeWiring.checkAndReportUrlIfMedia(
                resource.url.toString(),
                (u, mt, hdr) => _emit('onMediaDetected', {'url': u, 'mediaType': mt, 'headers': hdr}),
                pageUrl: _activeUrl,
              );
            },
            onReceivedError: (_, req, err) {
              if (req.isForMainFrame != true) return;
              _progressNotifier.value = (loading: false, progress: 100);
              if (mounted) setState(() => _errorMsg = err.description);
              _emit('onError', {'message': err.description, 'code': err.type.toNativeValue()});
            },
          ),
          if (widget.showProgress) DslWebEmbedBridgeWiring.buildProgressOverlay(_progressNotifier),
          if (_errorMsg != null) DslWebEmbedBridgeWiring.buildErrorBanner(
            theme: theme, errorMsg: _errorMsg!, onReload: reload,
            onToggleUa: () => setUa(_uaMode == 'desktop' ? 'mobile' : 'desktop'), onClearSiteData: () => clearSiteData(),
          ),
        ],
      ),
      ),
    );
  }
}
