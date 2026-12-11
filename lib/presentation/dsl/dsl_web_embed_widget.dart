import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/auth/oidc_webview_bridge.dart';
import '../../core/browser/hiker_ad_blocker.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/webview/embedded_webview_config.dart';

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

  @visibleForTesting
  static DslWebViewTestBuilder? debugWebViewBuilder;

  const DslWebEmbedWidget({
    super.key,
    required this.node,
    required this.props,
    required this.onEmitEvent,
    this.registry,
  });

  @override
  State<DslWebEmbedWidget> createState() => _DslWebEmbedWidgetState();
}

class _DslWebEmbedWidgetState extends State<DslWebEmbedWidget> implements DslWebEmbedHandle {
  InAppWebViewController? _controller;
  String _activeUrl = '';
  String _lastRequestedPropUrl = '';
  String _uaMode = 'desktop';
  bool _loading = false;
  int _progress = 0;
  String? _errorMsg;
  bool _blocked = false;

  String get _targetId => widget.node.id;

  @override
  void initState() {
    super.initState();
    _uaMode = widget.props['ua']?.toString().trim().isNotEmpty == true
        ? widget.props['ua'].toString().trim()
        : 'desktop';
    _syncPropUrl(widget.props['url']?.toString() ?? '', initial: true);
    widget.registry?.register(_targetId, this);
    HikerAdBlocker.instance.ensureLoaded();
  }

  @override
  void didUpdateWidget(covariant DslWebEmbedWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry || oldWidget.node.id != widget.node.id) {
      oldWidget.registry?.unregister(oldWidget.node.id, this);
      widget.registry?.register(_targetId, this);
    }
    final nextUa = widget.props['ua']?.toString().trim() ?? '';
    if (nextUa.isNotEmpty && nextUa != _uaMode && nextUa != (oldWidget.props['ua']?.toString().trim() ?? '')) {
      setUa(nextUa);
    }
    _syncPropUrl(widget.props['url']?.toString() ?? '', initial: false);
  }

  @override
  void dispose() {
    widget.registry?.unregister(_targetId, this);
    _controller = null;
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
      widget.onEmitEvent(acts, event: payload);
    }
  }

  Future<void> _syncNavState(InAppWebViewController? ctrl) async {
    if (ctrl == null || !mounted) return;
    try {
      final back = await ctrl.canGoBack();
      final forward = await ctrl.canGoForward();
      _emit('onNavigationChange', {'canGoBack': back, 'canGoForward': forward});
    } catch (_) {}
  }

  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    final next = url.trim();
    if (next.isEmpty) return;
    if (mounted) {
      setState(() {
        _activeUrl = next;
        _blocked = false;
        _errorMsg = null;
      });
    } else {
      _activeUrl = next;
    }
    final ctrl = _controller;
    if (ctrl != null) {
      await ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(next), headers: headers));
    }
  }

  @override
  Future<void> goBack() async {
    final ctrl = _controller;
    if (ctrl != null && await ctrl.canGoBack()) await ctrl.goBack();
  }

  @override
  Future<void> goForward() async {
    final ctrl = _controller;
    if (ctrl != null && await ctrl.canGoForward()) await ctrl.goForward();
  }

  @override
  Future<void> reload() async {
    await _controller?.reload();
  }

  @override
  Future<void> stopLoading() async {
    await _controller?.stopLoading();
  }

  @override
  Future<void> setUa(String ua) async {
    if (mounted) setState(() => _uaMode = ua);
    final ctrl = _controller;
    if (ctrl == null) return;
    final cfg = EmbeddedWebviewConfig.fromRaw(rawUrl: _activeUrl, extra: {'ua': ua});
    final effective = cfg.resolveEffectiveUa(isDesktopUa: cfg.defaultDesktopUa);
    await ctrl.setSettings(settings: InAppWebViewSettings(userAgent: effective));
    await ctrl.reload();
  }

  @override
  Widget build(BuildContext context) {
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
          nodeId: widget.node.id,
          initialUrl: _activeUrl,
          uaMode: _uaMode,
          handle: this,
          emitUrlChange: (u) {
            _activeUrl = u;
            _emit('onUrlChange', {'url': u});
          },
          emitTitleChange: (t) => _emit('onTitleChange', {'title': t}),
          emitProgress: (p) => _emit('onProgress', {'progress': p, 'loading': p < 100}),
          emitNavigationChange: (b, f) => _emit('onNavigationChange', {'canGoBack': b, 'canGoForward': f}),
          emitNewTab: (u) => _emit('onNewTab', {'url': u}),
          emitError: (m, c) => _emit('onError', {'message': m, 'code': c}),
        ),
      );
    }

    if (_blocked || (_activeUrl.isEmpty && _errorMsg != null)) {
      return _buildMessageBox(theme, icon: Icons.gpp_bad_outlined, message: _errorMsg ?? '已阻止不安全网址', minHeight: minH);
    }
    if (_activeUrl.isEmpty) {
      return _buildMessageBox(theme, icon: Icons.public_outlined, message: emptyText, minHeight: minH);
    }

    final cfg = EmbeddedWebviewConfig.fromRaw(
      rawUrl: _activeUrl,
      extra: {
        'ua': _uaMode,
        if (widget.props['blockRules'] is List) 'blockRules': widget.props['blockRules'],
      },
    );
    final allowNewTabs = widget.props['allowNewTabs'] != false;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minH),
      child: Stack(
        fit: StackFit.expand,
        children: [
          InAppWebView(
            key: ValueKey('dsl_web_${widget.node.id}'),
            initialUrlRequest: URLRequest(url: WebUri(_activeUrl)),
            initialSettings: InAppWebViewSettings(
              userAgent: cfg.resolveEffectiveUa(isDesktopUa: cfg.defaultDesktopUa),
              javaScriptEnabled: true,
              supportMultipleWindows: allowNewTabs,
              javaScriptCanOpenWindowsAutomatically: false,
              allowsInlineMediaPlayback: true,
              mediaPlaybackRequiresUserGesture: false,
              allowFileAccessFromFileURLs: false,
              allowUniversalAccessFromFileURLs: false,
              useShouldInterceptRequest: !Platform.isWindows,
              contentBlockers: cfg.buildContentBlockers(),
            ),
            onWebViewCreated: (ctrl) {
              _controller = ctrl;
              unawaited(OidcWebviewBridge.instance.syncSessionCookie(hasActiveWebView: true));
            },
            onLoadStart: (ctrl, uri) {
              final next = uri?.toString() ?? '';
              if (next.isNotEmpty) {
                _activeUrl = next;
                _emit('onUrlChange', {'url': next});
              }
              if (mounted) setState(() { _loading = true; _errorMsg = null; _progress = 10; });
              _emit('onProgress', {'progress': 10, 'loading': true});
              _syncNavState(ctrl);
            },
            onProgressChanged: (_, p) {
              if (mounted) setState(() { _progress = p; _loading = p < 100; });
              _emit('onProgress', {'progress': p, 'loading': p < 100});
            },
            onTitleChanged: (_, title) {
              final t = title?.trim() ?? '';
              if (t.isNotEmpty) _emit('onTitleChange', {'title': t});
            },
            onLoadStop: (ctrl, uri) {
              final next = uri?.toString() ?? '';
              if (next.isNotEmpty) {
                _activeUrl = next;
                _emit('onUrlChange', {'url': next});
              }
              if (mounted) setState(() { _loading = false; _progress = 100; });
              _emit('onProgress', {'progress': 100, 'loading': false});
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
            onCreateWindow: (ctrl, req) async {
              final target = req.request.url?.toString() ?? '';
              final norm = normalizeDslWebUrl(target);
              if (norm.blocked || (norm.url?.isEmpty ?? true)) return false;
              final onNewTab = widget.node.events['onNewTab'];
              if (allowNewTabs && onNewTab != null && onNewTab.isNotEmpty) {
                _emit('onNewTab', {'url': norm.url!});
              } else {
                await loadUrl(norm.url!);
              }
              return false;
            },
            shouldOverrideUrlLoading: (_, navAction) async {
              final target = navAction.request.url?.toString() ?? '';
              final norm = normalizeDslWebUrl(target);
              if (norm.blocked) return NavigationActionPolicy.CANCEL;
              final scheme = navAction.request.url?.scheme.toLowerCase() ?? '';
              if (scheme != 'http' && scheme != 'https' && scheme != 'about') {
                return NavigationActionPolicy.CANCEL;
              }
              OidcWebviewBridge.instance.syncIfAuthorizeUrl(navAction.request.url, hasActiveWebView: true);
              return NavigationActionPolicy.ALLOW;
            },
            shouldInterceptRequest: (_, req) async {
              if (Platform.isWindows) return null;
              if (HikerAdBlocker.instance.shouldBlock(req.url.toString())) {
                return WebResourceResponse(
                  contentType: 'text/plain',
                  data: Uint8List(0),
                  statusCode: 204,
                  reasonPhrase: 'Blocked',
                );
              }
              return null;
            },
            onReceivedError: (_, req, err) {
              if (req.isForMainFrame != true) return;
              if (mounted) setState(() { _loading = false; _errorMsg = err.description; });
              _emit('onError', {'message': err.description, 'code': err.type.toNativeValue()});
            },
          ),
          if (_loading && _progress < 100)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(value: _progress > 0 ? _progress / 100.0 : null, minHeight: 2),
            ),
          if (_errorMsg != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Material(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(_errorMsg!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer))),
                      TextButton(onPressed: reload, child: const Text('重试')),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMessageBox(ThemeData theme, {required IconData icon, required String message, required double minHeight}) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: theme.hintColor),
          const SizedBox(height: 8),
          Text(message, style: TextStyle(fontSize: 13, color: theme.hintColor)),
        ],
      ),
    );
  }
}
