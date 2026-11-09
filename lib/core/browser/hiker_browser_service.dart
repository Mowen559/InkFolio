import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../network/http_client.dart';
import '../database/app_database.dart';

/// 移动端内嵌浏览器与无头嗅探过盾中枢 (HikerBrowserService)
///
/// 具备三大核心能力：
/// 1. 人机验证过盾门禁 (Captcha Pass-Gate)：Cloudflare 5秒盾 / 滑动拼图半屏浮层，滑完秒关并回填 Cookie；
/// 2. 无头嗅探引擎 (Headless Media Sniffer)：静默加载抓包，毫秒级提取混淆隐藏的 .m3u8 / .mp4 直链；
/// 3. 单网页小程序与完整网页浏览模式 (In-App Browser)。
class HikerBrowserService {
  static final HikerBrowserService instance = HikerBrowserService._init();

  HikerBrowserService._init();

  /// 1. 人机验证过盾弹窗：以底部 Modal 呈现，过盾后自动捕获 Cookie 并关闭
  Future<bool> openCaptchaModal(
    BuildContext context, {
    required String url,
    String title = '安全人机验证',
    String? ruleTitle,
    VoidCallback? onVerified,
  }) async {
    final completer = Completer<bool>();

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.75,
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            children: [
              // 顶部状态栏与关闭按钮
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.security, color: Colors.indigo, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        if (!completer.isCompleted) completer.complete(false);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              // 真实 WebView 视口
              Expanded(
                child: InAppWebView(
                  initialUrlRequest: URLRequest(url: WebUri(url)),
                  initialSettings: InAppWebViewSettings(
                    userAgent: AppHttpClient.defaultUa,
                    javaScriptEnabled: true,
                    mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                    isInspectable: true,
                  ),
                  onLoadStop: (controller, uri) async {
                    if (uri == null) return;
                    // 检查是否通过 Cloudflare 或滑块验证
                    final cookies = await CookieManager.instance().getCookies(url: uri);
                    final cookieStr = cookies.map((c) => '${c.name}=${c.value}').join('; ');

                    // 出现 cf_clearance 或主页面加载成功，判定过盾完成
                    final isPassed = cookies.any((c) => c.name.contains('cf_clearance') || c.name.contains('session')) ||
                        !uri.toString().contains('challenge') && !uri.toString().contains('captcha');

                    if (isPassed && cookieStr.isNotEmpty) {
                      if (ruleTitle != null) {
                        await AppDatabase.instance.putVar('$ruleTitle@cookie', cookieStr);
                      }
                      if (onVerified != null) onVerified();
                      if (Navigator.of(ctx).canPop()) {
                        Navigator.of(ctx).pop();
                      }
                      if (!completer.isCompleted) completer.complete(true);
                    }
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    return completer.isCompleted ? await completer.future : false;
  }

  /// 2. 无头静默嗅探音视频直链 (Headless Media Sniffer)
  Future<String?> sniffMediaUrl({
    required String targetUrl,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final completer = Completer<String?>();
    HeadlessInAppWebView? headless;

    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        headless?.dispose();
        completer.complete(null);
      }
    });

    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(targetUrl)),
      initialSettings: InAppWebViewSettings(
        userAgent: AppHttpClient.defaultUa,
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
      ),
      shouldInterceptRequest: (controller, request) async {
        final reqUrl = request.url.toString();
        // 匹配常见流媒体特征 (.m3u8, .mp4, /video/, stream)
        if (_isMediaStream(reqUrl)) {
          if (!completer.isCompleted) {
            timer.cancel();
            completer.complete(reqUrl);
            Future.microtask(() => headless?.dispose());
          }
        }
        return null;
      },
      onLoadResource: (controller, resource) {
        final resUrl = resource.url.toString();
        if (_isMediaStream(resUrl)) {
          if (!completer.isCompleted) {
            timer.cancel();
            completer.complete(resUrl);
            Future.microtask(() => headless?.dispose());
          }
        }
      },
    );

    await headless.run();
    return completer.future;
  }

  /// 3. 打开全屏内嵌浏览器 (InAppBrowser)
  void openInAppBrowser(
    BuildContext context, {
    required String url,
    String? title,
    Function(String mediaUrl)? onMediaDetected,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _InAppBrowserScaffold(
          url: url,
          title: title,
          onMediaDetected: onMediaDetected,
        ),
      ),
    );
  }

  static bool _isMediaStream(String url) {
    final lower = url.toLowerCase().split('?')[0];
    return lower.endsWith('.m3u8') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.flv') ||
        lower.endsWith('.mp3') ||
        lower.contains('/hls/') ||
        lower.contains('video/mp4') ||
        lower.contains('playlist.m3u8');
  }
}

/// 沉浸式内嵌浏览器页面
class _InAppBrowserScaffold extends StatefulWidget {
  final String url;
  final String? title;
  final Function(String mediaUrl)? onMediaDetected;

  const _InAppBrowserScaffold({
    required this.url,
    this.title,
    this.onMediaDetected,
  });

  @override
  State<_InAppBrowserScaffold> createState() => _InAppBrowserScaffoldState();
}

class _InAppBrowserScaffoldState extends State<_InAppBrowserScaffold> {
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
              if (HikerBrowserService._isMediaStream(u)) {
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
                    const Icon(Icons.play_circle_fill, color: Colors.green, size: 28),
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
                          Navigator.of(context).pushNamed(
                            '/player',
                            arguments: {
                              'videoUrl': _detectedMediaUrl!,
                              'title': _pageTitle,
                            },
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
