import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/network/http_client.dart';
import '../../core/database/app_database.dart';

/// 海阔视界原生全端内嵌 Web 容器 (HikerEmbeddedWebview)
///
/// 具备四大核心能力：
/// 1. 深度对齐海阔视界 x5_webview_single 与小程序生态，零延迟沉浸直出；
/// 2. 实时流媒体嗅探 (.m3u8, .mp4, hls 等)，浮现微光直链播放胶囊；
/// 3. 支持高度自适应、指定高度及 100%&&float 充满父容器；
/// 4. 包含前进、后退、刷新及外部打开等轻量导航控制。
class HikerEmbeddedWebview extends StatefulWidget {
  final String url;
  final double? height;
  final String? ruleTitle;
  final Map<String, dynamic>? extra;
  final Function(String streamUrl)? onMediaDetected;

  const HikerEmbeddedWebview({
    super.key,
    required this.url,
    this.height,
    this.ruleTitle,
    this.extra,
    this.onMediaDetected,
  });

  @override
  State<HikerEmbeddedWebview> createState() => _HikerEmbeddedWebviewState();
}

class _HikerEmbeddedWebviewState extends State<HikerEmbeddedWebview> {
  InAppWebViewController? _webViewController;
  double _loadProgress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _detectedMediaUrl;
  String _pageTitle = '';
  bool _hasError = false;
  String _errorMessage = '';

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.ruleTitle ?? '网页应用';
  }

  bool _isMediaStream(String url) {
    final lower = url.toLowerCase().split('?')[0];
    return lower.endsWith('.m3u8') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.flv') ||
        lower.endsWith('.mp3') ||
        lower.contains('/hls/') ||
        lower.contains('video/mp4') ||
        lower.contains('playlist.m3u8');
  }

  void _onMediaFound(String mediaUrl) {
    if (_detectedMediaUrl == mediaUrl) return;
    if (mounted) {
      setState(() {
        _detectedMediaUrl = mediaUrl;
      });
    }
    if (widget.onMediaDetected != null) {
      widget.onMediaDetected!(mediaUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget webContent = Stack(
      children: [
        // 核心 WebView
        InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(widget.url)),
          initialSettings: InAppWebViewSettings(
            userAgent: AppHttpClient.defaultUa,
            javaScriptEnabled: true,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
            isInspectable: kDebugMode,
            allowsInlineMediaPlayback: true,
            mediaPlaybackRequiresUserGesture: false,
            useShouldInterceptRequest: true,
          ),
          onWebViewCreated: (controller) {
            _webViewController = controller;
          },
          onLoadStart: (controller, uri) {
            if (mounted) {
              setState(() {
                _loadProgress = 0.1;
                _hasError = false;
              });
            }
          },
          onProgressChanged: (controller, progress) {
            if (mounted) {
              setState(() {
                _loadProgress = progress / 100.0;
              });
            }
          },
          onTitleChanged: (controller, title) {
            if (mounted && title != null && title.isNotEmpty) {
              setState(() {
                _pageTitle = title;
              });
            }
          },
          onLoadStop: (controller, uri) async {
            if (!mounted) return;
            final canBack = await controller.canGoBack();
            final canForward = await controller.canGoForward();
            setState(() {
              _loadProgress = 1.0;
              _canGoBack = canBack;
              _canGoForward = canForward;
            });

            // 自动同步 Cookie
            if (uri != null && widget.ruleTitle != null) {
              try {
                final cookies = await CookieManager.instance().getCookies(url: uri);
                final cookieStr = cookies.map((c) => '${c.name}=${c.value}').join('; ');
                if (cookieStr.isNotEmpty) {
                  await AppDatabase.instance.putVar('${widget.ruleTitle}@cookie', cookieStr);
                }
              } catch (_) {}
            }
          },
          onReceivedError: (controller, request, error) {
            if (mounted) {
              setState(() {
                _hasError = true;
                _errorMessage = error.description;
              });
            }
          },
          shouldInterceptRequest: (controller, request) async {
            final reqUrl = request.url.toString();
            if (_isMediaStream(reqUrl)) {
              _onMediaFound(reqUrl);
            }
            return null;
          },
          onLoadResource: (controller, resource) {
            final resUrl = resource.url.toString();
            if (_isMediaStream(resUrl)) {
              _onMediaFound(resUrl);
            }
          },
        ),

        // 顶部精细进度条
        if (_loadProgress < 1.0)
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

        // 浮动媒体嗅探感知胶囊
        if (_detectedMediaUrl != null)
          Positioned(
            bottom: 16,
            left: 20,
            right: 20,
            child: Center(
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(30),
                color: Colors.transparent,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF6366F1), Color(0xFF4F46E5)],
                    ),
                    borderRadius: BorderRadius.circular(30),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.indigo.withOpacity(0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.play_circle_filled_rounded, color: Colors.white, size: 22),
                      const SizedBox(width: 8),
                      const Text(
                        '已嗅探到流媒体直链',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(width: 12),
                      InkWell(
                        onTap: () {
                          if (widget.onMediaDetected != null && _detectedMediaUrl != null) {
                            widget.onMediaDetected!(_detectedMediaUrl!);
                          }
                        },
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.25),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            '立即起播',
                            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => setState(() => _detectedMediaUrl = null),
                        child: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // 错误提示蒙层
        if (_hasError)
          Positioned.fill(
            child: Container(
              color: theme.scaffoldBackgroundColor.withOpacity(0.95),
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, size: 42, color: Colors.amber),
                    const SizedBox(height: 12),
                    const Text('网页载入遇到问题', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 6),
                    Text(
                      _errorMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => _webViewController?.reload(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('重新加载'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    // 顶部迷你控制栏（前进、后退、刷新、原链接）
    Widget miniToolbar = Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor.withOpacity(0.08),
            width: 0.8,
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_rounded, size: 15),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: _canGoBack ? () => _webViewController?.goBack() : null,
          ),
          IconButton(
            icon: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: _canGoForward ? () => _webViewController?.goForward() : null,
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: () => _webViewController?.reload(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _pageTitle,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            widget.url,
            style: TextStyle(fontSize: 11, color: theme.hintColor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );

    // 如果指定了高度，则固定容器
    if (widget.height != null) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.dividerColor.withOpacity(0.12),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            miniToolbar,
            Expanded(child: webContent),
          ],
        ),
      );
    }

    // 未指定高度时，充满父空间 (沉浸式全屏)
    return Column(
      children: [
        miniToolbar,
        Expanded(child: webContent),
      ],
    );
  }
}
