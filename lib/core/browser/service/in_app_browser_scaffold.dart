import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../network/http_client.dart';
import '../../router/hiker_media_router.dart';
import '../webview_scroll_support.dart';
import 'headless_media_url_sniffer.dart';

/// 沉浸式内嵌浏览器页面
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

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.title ?? '网页浏览';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_pageTitle, style: const TextStyle(fontSize: 16)),
            Text(
              widget.url,
              style: TextStyle(fontSize: 11, color: theme.hintColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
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
            onWebViewCreated: (c) => _webViewController = c,
            onTitleChanged: (c, t) {
              if (t != null && t.isNotEmpty) setState(() => _pageTitle = t);
            },
            onProgressChanged: (c, p) {
              setState(() => _progress = p / 100);
            },
            onLoadResource: (c, res) {
              final u = res.url.toString();
              if (HeadlessMediaUrlSniffer.isMediaStream(u)) {
                setState(() => _detectedMediaUrl = u);
              }
            },
          ),
          if (_progress < 1.0)
            LinearProgressIndicator(value: _progress, minHeight: 3),
        ],
      ),
      bottomNavigationBar: _detectedMediaUrl != null
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                    ElevatedButton(
                      onPressed: () {
                        if (widget.onMediaDetected != null) {
                          widget.onMediaDetected!(_detectedMediaUrl!);
                        } else {
                          HikerMediaRouter.openDetected(
                            context,
                            _detectedMediaUrl!,
                            title: _pageTitle,
                            detailUrl: widget.url,
                          );
                        }
                      },
                      child: const Text('立即播放'),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
