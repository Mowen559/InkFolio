import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../device/tv_remote_key_mapper.dart';
import '../../network/http_client.dart';
import '../../router/hiker_media_router.dart';
import '../../../presentation/components/tv_focusable_card.dart';
import '../../../presentation/components/webview/embedded_webview_chrome.dart';
import '../webview_scroll_support.dart';
import 'headless_media_url_sniffer.dart';

/// 沉浸式内嵌浏览器页面（支持平滑进度条、错误重试、TV 遥控器导航与网页优先后退）
class InAppBrowserScaffold extends StatefulWidget {
  final String url;
  final String? title;
  final Function(String mediaUrl)? onMediaDetected;

  const InAppBrowserScaffold({
    super.key,
    required this.url,
    this.title,
    this.onMediaDetected,
  });

  @override
  State<InAppBrowserScaffold> createState() => _InAppBrowserScaffoldState();
}

class _InAppBrowserScaffoldState extends State<InAppBrowserScaffold> {
  InAppWebViewController? _webViewController;
  double _progress = 0;
  String? _detectedMediaUrl;
  String _pageTitle = '';
  String _currentUrl = '';
  bool _canGoBack = false;
  bool _hasError = false;
  String _errorMessage = '';

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.title ?? '网页浏览';
    _currentUrl = widget.url;
  }

  Future<void> _syncNavState(InAppWebViewController controller) async {
    final canBack = await controller.canGoBack();
    if (mounted) setState(() => _canGoBack = canBack);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && _canGoBack) {
          await _webViewController?.goBack();
        }
      },
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (TvRemoteKeyMapper.isPreviousEpisodeKey(key) ||
              key == LogicalKeyboardKey.pageUp) {
            _webViewController?.scrollBy(x: 0, y: -360, animated: true);
            return KeyEventResult.handled;
          }
          if (TvRemoteKeyMapper.isNextEpisodeKey(key) ||
              key == LogicalKeyboardKey.pageDown) {
            _webViewController?.scrollBy(x: 0, y: 360, animated: true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_pageTitle,
                    style: const TextStyle(fontSize: 16),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(
                  _currentUrl,
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            actions: [
              if (_canGoBack)
                TvFocusable(
                  onTap: () => _webViewController?.goBack(),
                  borderRadius: BorderRadius.circular(20),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: '网页后退',
                    onPressed: () => _webViewController?.goBack(),
                  ),
                ),
              TvFocusable(
                onTap: () => _webViewController?.reload(),
                borderRadius: BorderRadius.circular(20),
                child: IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: '刷新页面',
                  onPressed: () => _webViewController?.reload(),
                ),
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
                  transparentBackground: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                ),
                onWebViewCreated: (c) => _webViewController = c,
                onLoadStart: (c, uri) {
                  if (!mounted) return;
                  setState(() {
                    _hasError = false;
                    _progress = 0.08;
                    if (uri != null) _currentUrl = uri.toString();
                  });
                },
                onTitleChanged: (c, t) {
                  if (mounted && t != null && t.isNotEmpty) {
                    setState(() => _pageTitle = t);
                  }
                },
                onProgressChanged: (c, p) {
                  if (mounted) setState(() => _progress = p / 100);
                },
                onLoadStop: (c, uri) {
                  if (mounted && uri != null) {
                    setState(() => _currentUrl = uri.toString());
                  }
                  unawaited(_syncNavState(c));
                },
                onReceivedError: (_, request, error) {
                  if (request.isForMainFrame != true) return;
                  if (mounted) {
                    setState(() {
                      _hasError = true;
                      _errorMessage = error.description;
                    });
                  }
                },
                onLoadResource: (c, res) {
                  final u = res.url.toString();
                  if (HeadlessMediaUrlSniffer.isMediaStream(u)) {
                    setState(() => _detectedMediaUrl = u);
                  }
                },
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: (_progress > 0 && _progress < 1.0 && !_hasError)
                        ? 1.0
                        : 0.0,
                    duration: const Duration(milliseconds: 220),
                    child: LinearProgressIndicator(
                      value: _progress.clamp(0.05, 1.0),
                      minHeight: 3,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ),
              ),
              if (_hasError)
                EmbeddedWebviewErrorOverlay(
                  errorMessage: _errorMessage,
                  failedUrl: _currentUrl,
                  onRetry: () => _webViewController?.reload(),
                ),
            ],
          ),
          bottomNavigationBar: _detectedMediaUrl != null
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  color: theme.colorScheme.primaryContainer,
                  child: SafeArea(
                    child: Row(
                      children: [
                        const Icon(Icons.play_circle_fill,
                            color: Colors.green, size: 28),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            '已嗅探到可播放音视频流！',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        TvFocusable(
                          autoFocus: true,
                          onTap: _playDetectedMedia,
                          borderRadius: BorderRadius.circular(20),
                          child: ElevatedButton(
                            onPressed: _playDetectedMedia,
                            child: const Text('立即播放'),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  void _playDetectedMedia() {
    final mediaUrl = _detectedMediaUrl;
    if (mediaUrl == null) return;
    if (widget.onMediaDetected != null) {
      widget.onMediaDetected!(mediaUrl);
    } else {
      HikerMediaRouter.openDetected(
        context,
        mediaUrl,
        title: _pageTitle,
        detailUrl: widget.url,
      );
    }
  }
}
