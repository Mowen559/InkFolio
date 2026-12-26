import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../presentation/components/webview/embedded_webview_bridge.dart';
import '../../presentation/components/webview/embedded_webview_content_resolver.dart';
import '../../presentation/components/webview/webview_image_long_press_helper.dart';
import '../auth/oidc_webview_bridge.dart';
import '../market/import/rule_click_import_handler.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../router/hiker_media_router.dart';
import 'headless_media_sniffer.dart';
import 'webview_scroll_support.dart';

/// 沉浸式内嵌浏览器页面
///
/// 具备网页前进/后退/刷新、实时 URL 同步、恶意深链协议拦截、
/// 多条媒体流实时嗅探收集与一键选播能力。
class InAppBrowserPage extends StatefulWidget {
  final String url;
  final String? title;
  final Function(String mediaUrl)? onMediaDetected;

  const InAppBrowserPage({
    super.key,
    required this.url,
    this.title,
    this.onMediaDetected,
  });

  @override
  State<InAppBrowserPage> createState() => _InAppBrowserPageState();
}

class _InAppBrowserPageState extends State<InAppBrowserPage> {
  InAppWebViewController? _webViewController;
  final EmbeddedWebviewBridge _bridge = EmbeddedWebviewBridge();
  double _progress = 0;
  final List<String> _detectedStreams = [];
  String _pageTitle = '';
  String _currentUrl = '';
  bool _canGoBack = false;
  bool _canGoForward = false;

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.title ?? '网页浏览';
    _currentUrl = widget.url;
  }

  Future<void> _updateNavHistoryState() async {
    final c = _webViewController;
    if (c == null || !mounted) return;
    final back = await c.canGoBack();
    final forward = await c.canGoForward();
    if (mounted) {
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    }
  }

  void _recordMediaCandidate(String url) {
    final best = HeadlessMediaSniffer.pickBestMediaStream([url]);
    if (best == null) return;
    if (!_detectedStreams.contains(best)) {
      setState(() => _detectedStreams.insert(0, best));
    }
  }

  void _playStream(String streamUrl) {
    if (widget.onMediaDetected != null) {
      widget.onMediaDetected!(streamUrl);
    } else {
      HikerMediaRouter.openDetected(
        context,
        streamUrl,
        title: _pageTitle,
        detailUrl: _currentUrl,
      );
    }
  }

  void _showStreamPickerSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const Icon(Icons.playlist_play_rounded, color: Colors.green),
                  const SizedBox(width: 8),
                  Text(
                    '已嗅探媒体流 (${_detectedStreams.length})',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _detectedStreams.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, idx) {
                  final stream = _detectedStreams[idx];
                  return ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 13,
                      child: Text('${idx + 1}', style: const TextStyle(fontSize: 11)),
                    ),
                    title: Text(
                      stream,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: const Icon(Icons.play_arrow_rounded, color: Colors.green),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _playStream(stream);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_canGoBack && _webViewController != null) {
          await _webViewController!.goBack();
          await _updateNavHistoryState();
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_pageTitle, style: const TextStyle(fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                _currentUrl,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              tooltip: '后退',
              onPressed: _canGoBack
                  ? () async {
                      await _webViewController?.goBack();
                      await _updateNavHistoryState();
                    }
                  : null,
            ),
            IconButton(
              icon: const Icon(Icons.arrow_forward_ios_rounded, size: 18),
              tooltip: '前进',
              onPressed: _canGoForward
                  ? () async {
                      await _webViewController?.goForward();
                      await _updateNavHistoryState();
                    }
                  : null,
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '刷新',
              onPressed: () => _webViewController?.reload(),
            ),
          ],
        ),
        body: Stack(
          children: [
            InAppWebView(
              gestureRecognizers: WebviewScrollSupport.buildGestureRecognizers(
                isCompactCard: false,
              ),
              initialUrlRequest: URLRequest(url: WebUri(widget.url)),
              initialSettings: InAppWebViewSettings(
                userAgent: AppHttpClient.defaultUa,
                javaScriptEnabled: true,
                allowsInlineMediaPlayback: true,
              ),
              onWebViewCreated: (c) {
                _webViewController = c;
                _bridge.registerHandlers(
                  c,
                  contextProvider: () => context,
                  isMounted: () => mounted,
                  onSniffedMedia: _recordMediaCandidate,
                  onOpenMedia: _playStream,
                  onEvalPrivateJs: (code) => EmbeddedWebviewContentResolver.evaluateFbaLazyRule(
                    code,
                    currentUrl: _currentUrl,
                  ),
                );
              },
              onTitleChanged: (c, t) {
                if (t != null && t.isNotEmpty && mounted) setState(() => _pageTitle = t);
              },
              onProgressChanged: (c, p) {
                if (mounted) setState(() => _progress = p / 100);
              },
              onLoadStart: (c, uri) {
                if (uri != null && mounted) {
                  setState(() => _currentUrl = uri.toString());
                }
                _updateNavHistoryState();
              },
              onLoadStop: (c, uri) async {
                await EmbeddedWebviewBridge.injectInto(c);
                if (uri != null) {
                  if (mounted) setState(() => _currentUrl = uri.toString());
                  try {
                    await HybridCookieBridge.instance.syncFromWebview(Uri.parse(uri.toString()));
                  } catch (_) {}
                }
                await _updateNavHistoryState();
              },
              shouldOverrideUrlLoading: (_, navAction) async {
                final uri = navAction.request.url;
                if (uri != null) {
                  final raw = uri.toString();
                  var decoded = raw;
                  try {
                    decoded = Uri.decodeComponent(raw);
                  } catch (_) {}
                  if (RuleClickImportHandler.isImportUrl(raw) ||
                      RuleClickImportHandler.isImportUrl(decoded)) {
                    final cmd = RuleClickImportHandler.isImportUrl(raw) ? raw : decoded;
                    if (mounted) {
                      RuleClickImportHandler.promptAndImport(context, rawCommand: cmd);
                    }
                    return NavigationActionPolicy.CANCEL;
                  }
                  final scheme = uri.scheme.toLowerCase();
                  if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'data') {
                    return NavigationActionPolicy.CANCEL;
                  }
                  OidcWebviewBridge.instance.syncIfAuthorizeUrl(uri, hasActiveWebView: true);
                }
                return NavigationActionPolicy.ALLOW;
              },
              onLoadResource: (c, res) {
                final u = res.url?.toString() ?? '';
                if (u.isNotEmpty && HeadlessMediaSniffer.isMediaStream(u)) {
                  _recordMediaCandidate(u);
                }
              },
              onLongPressHitTestResult: (c, hit) =>
                  WebviewImageLongPressHelper.handleHitTest(context, c, hit),
            ),
            if (_progress < 1.0) LinearProgressIndicator(value: _progress, minHeight: 3),
          ],
        ),
        bottomNavigationBar: _detectedStreams.isNotEmpty ? _buildSniffedBar(theme) : null,
      ),
    );
  }

  Widget _buildSniffedBar(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: theme.colorScheme.primaryContainer,
      child: SafeArea(
        child: Row(
          children: [
            const Icon(Icons.play_circle_fill, color: Colors.green, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '已嗅探 ${_detectedStreams.length} 条可播放音视频流',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            if (_detectedStreams.length > 1)
              TextButton(
                onPressed: _showStreamPickerSheet,
                child: const Text('选源'),
              ),
            const SizedBox(width: 6),
            FilledButton(
              onPressed: () => _playStream(_detectedStreams.first),
              child: const Text('立即播放'),
            ),
          ],
        ),
      ),
    );
  }
}
