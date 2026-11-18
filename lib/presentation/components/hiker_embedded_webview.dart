import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/network/http_client.dart';
import '../../core/database/app_database.dart';
import '../../core/router/hiker_action_parser.dart';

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
  bool _isDesktopUa = false;
  String? _customUa;
  Timer? _cookieSyncTimer;

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.ruleTitle ?? '网页应用';
    _initUserAgent();

    // 启动原生 Cookie 定时同频感知看门狗，确保异步/AJAX/扫码登录凭据及时落库
    _cookieSyncTimer = Timer.periodic(const Duration(milliseconds: 2000), (_) {
      _syncNativeCookies();
    });
  }

  @override
  void dispose() {
    _cookieSyncTimer?.cancel();
    super.dispose();
  }

  void _initUserAgent() {
    final rawUa = widget.extra?['ua']?.toString() ??
        widget.extra?['UA']?.toString() ??
        widget.extra?['User-Agent']?.toString() ??
        widget.extra?['user-agent']?.toString();

    if (rawUa != null && rawUa.trim().isNotEmpty) {
      final trimmed = rawUa.trim();
      final lower = trimmed.toLowerCase();
      if (lower == 'pc' || lower == 'pc_ua' || lower == 'desktop') {
        _isDesktopUa = true;
        _customUa = null;
      } else if (lower == 'mobile' || lower == 'phone' || lower == 'mobile_ua') {
        _isDesktopUa = false;
        _customUa = null;
      } else {
        _customUa = trimmed;
        _isDesktopUa = trimmed.contains('Windows') ||
            trimmed.contains('Macintosh') ||
            trimmed.contains('x86_64') ||
            trimmed.contains('WOW64');
      }
    } else {
      // 平台自适应：PC 桌面端（Windows / macOS / Linux）默认采用 Chrome 桌面端 UA，移动端默认采用 Android UA
      _isDesktopUa = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
      _customUa = null;
    }
  }

  String _resolveEffectiveUa() {
    if (_customUa != null && _customUa!.isNotEmpty) return _customUa!;
    return _isDesktopUa ? AppHttpClient.defaultDesktopUa : AppHttpClient.defaultUa;
  }

  Future<void> _toggleUaMode() async {
    setState(() {
      _isDesktopUa = !_isDesktopUa;
      _customUa = null;
    });
    if (_webViewController != null) {
      final newUa = _resolveEffectiveUa();
      await _webViewController!.setSettings(
        settings: InAppWebViewSettings(userAgent: newUa),
      );
      _webViewController!.reload();
    }
  }

  Future<void> _syncNativeCookies([WebUri? uri]) async {
    if (_webViewController == null) return;
    try {
      final targetUri = uri ?? await _webViewController!.getUrl();
      if (targetUri != null) {
        final cookies = await CookieManager.instance().getCookies(url: targetUri);
        final cookieStr = cookies.map((c) => '${c.name}=${c.value}').join('; ');
        if (cookieStr.isNotEmpty) {
          final title = widget.ruleTitle?.trim();
          if (title != null && title.isNotEmpty) {
            await AppDatabase.instance.putVar('$title@cookie', cookieStr);
          }
          await AppDatabase.instance.putVar('cookie', cookieStr);
          if (targetUri.host.isNotEmpty) {
            await AppDatabase.instance.putVar('${targetUri.host}@cookie', cookieStr);
          }
        }
      }
    } catch (_) {}
  }

  bool _isMediaStream(String url) =>
      HikerActionParser.parseMediaNavigation(url) != null;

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

  Future<void> _injectBridge(InAppWebViewController controller) async {
    const bridgeScript = '''
    (function() {
      if (window.fy_bridge_app && window.fy_bridge_app.__initialized) return;
      var bridge = {
        __initialized: true,
        writeFile: function(path, content) {
          try {
            var str = (content === null || content === undefined) ? '' : ((typeof content === 'object') ? JSON.stringify(content) : String(content));
            window.flutter_inappwebview.callHandler('hikerBridgeWriteFile', String(path || ''), str);
          } catch(_) {}
        },
        toast: function(msg) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeToast', String(msg || '')); } catch(_) {}
        },
        back: function(refresh) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeBack', refresh !== false); } catch(_) {}
        },
        refreshPage: function() {
          try { window.flutter_inappwebview.callHandler('hikerBridgeBack', true); } catch(_) {}
        },
        putVar: function(k, v) {
          try { window.flutter_inappwebview.callHandler('hikerBridgePutVar', String(k || ''), String(v ?? '')); } catch(_) {}
        },
        getVar: function(k, def) {
          try { return window.flutter_inappwebview.callHandler('hikerBridgeGetVar', String(k || ''), String(def || '')); } catch(_) { return def || ''; }
        },
        getCookie: function() {
          return document.cookie || '';
        }
      };
      window.fy_bridge_app = bridge;
      window.fba = bridge;
      if (!window.back) window.back = bridge.back;
      if (!window.refreshPage) window.refreshPage = bridge.refreshPage;
    })();
    ''';
    try {
      await controller.evaluateJavascript(source: bridgeScript);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveUa = _resolveEffectiveUa();

    Widget webContent = Stack(
      children: [
        // 核心 WebView
        InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(widget.url)),
          initialSettings: InAppWebViewSettings(
            userAgent: effectiveUa,
            javaScriptEnabled: true,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
            isInspectable: kDebugMode,
            allowsInlineMediaPlayback: true,
            mediaPlaybackRequiresUserGesture: false,
            useShouldInterceptRequest: true,
          ),
          onWebViewCreated: (controller) {
            _webViewController = controller;

            // 注册海阔视界 fy_bridge_app 原生桥接能力
            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeWriteFile',
              callback: (args) async {
                final path = args.isNotEmpty ? args[0].toString() : '';
                final content = args.length > 1 ? args[1].toString() : '';
                debugPrint('[fy_bridge_app] writeFile: $path, len=${content.length}');
                if (path.isNotEmpty) {
                  if (widget.ruleTitle != null) {
                    await AppDatabase.instance.putVar('${widget.ruleTitle}@$path', content);
                  }
                  await AppDatabase.instance.putVar(path, content);
                  try {
                    var rel = path.trim();
                    if (rel.startsWith('hiker://files/')) {
                      rel = rel.substring('hiker://files/'.length);
                    } else if (rel.startsWith('file://')) {
                      rel = rel.replaceFirst(RegExp(r'^file://+'), '');
                    }
                    rel = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
                    final segments = rel.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
                    if (segments.isNotEmpty) {
                      final rootDir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files');
                      final targetFile = File('${rootDir.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');
                      targetFile.parent.createSync(recursive: true);
                      targetFile.writeAsStringSync(content);
                    }
                  } catch (e) {
                    debugPrint('[fy_bridge_app] disk write error: $e');
                  }
                }
                return {'success': true};
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeToast',
              callback: (args) {
                final msg = args.isNotEmpty ? args[0].toString() : '';
                if (msg.isNotEmpty && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
                  );
                }
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeBack',
              callback: (args) {
                if (mounted) {
                  Navigator.of(context).maybePop();
                }
              },
            );

            // 升级：键名存取健壮性对齐，杜绝重复前缀与读取落空
            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgePutVar',
              callback: (args) async {
                final k = args.isNotEmpty ? args[0].toString().trim() : '';
                final v = args.length > 1 ? args[1].toString() : '';
                if (k.isNotEmpty) {
                  final pureKey = k.contains('@') ? k.split('@').last.trim() : k;
                  final title = widget.ruleTitle?.trim();

                  // 1. 原键直接入库
                  await AppDatabase.instance.putVar(k, v);

                  // 2. 规则前缀键: ruleTitle@pureKey
                  if (title != null && title.isNotEmpty) {
                    await AppDatabase.instance.putVar('$title@$pureKey', v);
                  }

                  // 3. 剥离前缀的全局纯键: pureKey (确保 getMyVar 无论是带前缀还是纯 key 都能命中)
                  if (pureKey.isNotEmpty && pureKey != k) {
                    await AppDatabase.instance.putVar(pureKey, v);
                  }
                }
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeGetVar',
              callback: (args) async {
                final k = args.isNotEmpty ? args[0].toString().trim() : '';
                final def = args.length > 1 ? args[1].toString() : '';
                if (k.isNotEmpty) {
                  final pureKey = k.contains('@') ? k.split('@').last.trim() : k;
                  final title = widget.ruleTitle?.trim();

                  if (title != null && title.isNotEmpty) {
                    final res = await AppDatabase.instance.getVar('$title@$pureKey');
                    if (res != null && res.isNotEmpty) return res;
                  }
                  final resExact = await AppDatabase.instance.getVar(k);
                  if (resExact != null && resExact.isNotEmpty) return resExact;
                  final resPure = await AppDatabase.instance.getVar(pureKey);
                  if (resPure != null && resPure.isNotEmpty) return resPure;
                }
                return def;
              },
            );
          },
          onLoadStart: (controller, uri) {
            if (mounted) {
              setState(() {
                _loadProgress = 0.1;
                _hasError = false;
              });
            }
            _injectBridge(controller);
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

            // 1. 确保 fy_bridge_app 桥接已完全就绪
            await _injectBridge(controller);

            // 2. 自动注入并执行规则声明的 extra['js'] 脚本 (如阿里云盘 token 提取轮询等)
            final extraJs = widget.extra?['js']?.toString();
            if (extraJs != null && extraJs.isNotEmpty) {
              try {
                final runnerSource = '''
                (function() {
                  try {
                    $extraJs
                  } catch(e) {
                    console.error('[HikerExtraJs] 执行异常: ' + e);
                  }
                })();
                ''';
                await controller.evaluateJavascript(source: runnerSource);
              } catch (e) {
                debugPrint('[HikerEmbeddedWebview] extra.js 注入执行异常: $e');
              }
            }

            // 3. 自动同步并持久化 Cookie
            if (uri != null) {
              await _syncNativeCookies(uri);
            }
          },
          shouldOverrideUrlLoading: (controller, navigationAction) async {
            final uri = navigationAction.request.url;
            if (uri != null) {
              final scheme = uri.scheme.toLowerCase();
              if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'data') {
                debugPrint('[HikerEmbeddedWebview] 拦截非标准网页协议外跳: $uri');
                return NavigationActionPolicy.CANCEL;
              }
            }
            return NavigationActionPolicy.ALLOW;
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
          IconButton(
            icon: Icon(
              _isDesktopUa ? Icons.desktop_windows_rounded : Icons.phone_android_rounded,
              size: 16,
              color: _isDesktopUa ? theme.colorScheme.primary : theme.hintColor,
            ),
            tooltip: _isDesktopUa ? '当前为电脑版 UA (点击切换为手机版)' : '当前为手机版 UA (点击切换为电脑版)',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: _toggleUaMode,
          ),
          const SizedBox(width: 6),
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
