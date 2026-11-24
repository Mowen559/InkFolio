import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/browser/hiker_ad_blocker.dart';
import '../../core/database/app_database.dart';
import '../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../core/engine/hiker_debug_console.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_x5_event_bus.dart';
import '../../core/network/http_client.dart';
import '../../core/network/hybrid_cookie_bridge.dart';
import '../../core/player/audio_service.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/router/hiker_media_router.dart';
import '../../domain/models/rule.dart';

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
  final bool showToolbar;
  final VoidCallback? onBack;
  final void Function(String playlistJson)? onPlayVideos;

  const HikerEmbeddedWebview({
    super.key,
    required this.url,
    this.height,
    this.ruleTitle,
    this.extra,
    this.onMediaDetected,
    this.showToolbar = false,
    this.onBack,
    this.onPlayVideos,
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
  StreamSubscription<HikerX5Event>? _x5Sub;
  double? _dynamicHeight;

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.ruleTitle ?? '网页应用';
    _dynamicHeight = widget.height;
    _initUserAgent();
    unawaited(HikerAdBlocker.instance.ensureLoaded());

    _x5Sub = HikerX5EventBus.instance.stream.listen(_onX5Event);

    // 启动原生 Cookie 定时同频感知看门狗，确保异步/AJAX/扫码登录凭据及时落库
    _cookieSyncTimer = Timer.periodic(const Duration(milliseconds: 2000), (_) {
      _syncNativeCookies();
    });
  }

  @override
  void dispose() {
    _x5Sub?.cancel();
    _cookieSyncTimer?.cancel();
    super.dispose();
  }

  void _onX5Event(HikerX5Event event) {
    if (!mounted) return;
    if (event.ruleTitle != null &&
        widget.ruleTitle != null &&
        event.ruleTitle != widget.ruleTitle) {
      return;
    }
    if (event.kind == HikerX5EventKind.refreshUrl && event.payload.trim().isNotEmpty) {
      final payload = event.payload.trim();
      if (_isDataOrHtml(payload)) {
        final html = _extractHtmlContent(payload);
        _webViewController?.loadData(
          data: html,
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: WebUri('about:blank'),
        );
      } else {
        _webViewController?.loadUrl(
          urlRequest: URLRequest(url: WebUri(payload)),
        );
      }
    } else if (event.kind == HikerX5EventKind.refreshDesc) {
      final parsedHeight = _parseX5DescHeight(event.payload);
      if (parsedHeight != null) {
        setState(() => _dynamicHeight = parsedHeight);
      }
    }
  }

  static bool _isDataOrHtml(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.startsWith('data:text/html') ||
        lower.startsWith('data:text/plain') ||
        lower.startsWith('data:application/xhtml+xml') ||
        lower.startsWith('data:image/svg+xml') ||
        lower.startsWith('<!doctype') ||
        lower.startsWith('<html') ||
        lower.startsWith('<div') ||
        lower.startsWith('<body');
  }

  static String _extractHtmlContent(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('data:')) {
      return trimmed;
    }
    final commaIndex = trimmed.indexOf(',');
    if (commaIndex == -1) return trimmed;

    final meta = trimmed.substring(0, commaIndex).toLowerCase();
    final payload = trimmed.substring(commaIndex + 1);

    if (meta.contains('base64')) {
      try {
        final normalized = payload.replaceAll(RegExp(r'\s+'), '');
        return utf8.decode(base64Decode(normalized), allowMalformed: true);
      } catch (_) {
        return payload;
      }
    }

    try {
      return Uri.decodeComponent(payload);
    } catch (_) {
      try {
        return Uri.decodeQueryComponent(payload);
      } catch (_) {
        return payload;
      }
    }
  }

  static String? _resolveLocalFileContent(String raw) {
    if (raw.startsWith('hiker://files/') || raw.startsWith('file://')) {
      try {
        final file = EngineFileSystemBridge.resolveReadableHikerFile(raw);
        if (file != null && file.existsSync()) {
          return file.readAsStringSync();
        }
      } catch (_) {}
    }
    return null;
  }

  double? _parseX5DescHeight(String desc) {
    final parts = desc.split('&&');
    for (final raw in parts) {
      final trimmed = raw.trim().toLowerCase();
      if (trimmed == '0') return 0;
      final n = double.tryParse(trimmed.replaceAll('px', '').replaceAll('dp', ''));
      if (n != null && n >= 0) return n;
    }
    return null;
  }

  UnmodifiableListView<UserScript> _buildInitialUserScripts() {
    final scripts = <UserScript>[];
    final preInject = widget.extra?['jsLoadingInject']?.toString().trim();
    if (preInject != null && preInject.isNotEmpty) {
      scripts.add(
        UserScript(
          source: preInject,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }
    return UnmodifiableListView<UserScript>(scripts);
  }

  Future<String> _evaluateFbaLazyRule(String lazyExpr) async {
    final action = HikerActionParser.parseScriptAction(lazyExpr);
    final code = action?.executionCode ?? lazyExpr;
    if (code.trim().isEmpty) return '';
    HikerRule? rule;
    if (widget.ruleTitle != null && widget.ruleTitle!.isNotEmpty) {
      rule = await AppDatabase.instance.getRuleByTitle(widget.ruleTitle!);
    }
    final activeRule = rule ??
        HikerRule(
          id: 'x5_bridge',
          title: widget.ruleTitle ?? 'x5',
          url: widget.url,
        );
    final runner = HikerIsolateRunner(rule: activeRule, timeout: const Duration(seconds: 25));
    try {
      await runner.initSandbox(
        currentUrl: widget.url,
        input: action?.baseUrl ?? widget.url,
      );
      final items = await runner.executeCode('js:$code', fromAction: true);
      if (items.isEmpty) return '';
      return items.first.url?.isNotEmpty == true ? items.first.url! : items.first.title;
    } catch (e) {
      HikerDebugConsole.instance.record(
        ruleTitle: activeRule.title,
        message: 'fba.parseLazyRule error: $e',
        level: 'error',
      );
      return '';
    } finally {
      runner.dispose();
    }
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
        final parsed = Uri.tryParse(targetUri.toString());
        if (parsed != null && parsed.host.isNotEmpty) {
          final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
            parsed,
            ruleTitle: widget.ruleTitle,
            userAgent: _resolveEffectiveUa(),
          );
          if (cookieStr.isNotEmpty) {
            await AppDatabase.instance.putVar('cookie', cookieStr);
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
    // 关键架构守卫：后台静默嗅探到流时仅更新底部感知胶囊，绝不能自动触发全局起播路由，
    // 避免网页多次切片拉取或并发资源探测触发连续弹出好几个播放器窗口。
    // 起播动作必须由用户显式点击底部胶囊“立即起播”发起。
  }

  void _handleBridgePlayVideos(String rawJson) {
    if (widget.onPlayVideos != null) {
      widget.onPlayVideos!(rawJson);
      return;
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List && decoded.isNotEmpty) {
        AudioTrack? currentTrack;
        final List<AudioTrack> playlist = [];
        for (final item in decoded) {
          if (item is Map) {
            final title = item['title']?.toString() ?? '未知音频';
            final url = item['url']?.toString() ?? '';
            final isUse = item['use'] == true;
            if (url.isNotEmpty) {
              final track = AudioTrack(
                id: url,
                title: AudioMetadataCleaner.cleanTitle(title, fallbackTitle: widget.ruleTitle),
                artist: AudioMetadataCleaner.cleanArtist(widget.ruleTitle, fallbackArtist: '心理FM'),
                url: url,
                ruleTitle: widget.ruleTitle,
              );
              playlist.add(track);
              if (isUse) {
                currentTrack = track;
              }
            }
          }
        }
        currentTrack ??= playlist.isNotEmpty ? playlist.first : null;
        if (currentTrack != null && mounted) {
          HikerMediaRouter.openAudio(context, currentTrack, playlist: playlist);
        }
      }
    } catch (e) {
      debugPrint('[HikerEmbeddedWebview] playVideos parse error: $e');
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
        clearVar: function(k) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeClearVar', String(k || '')); } catch(_) {}
        },
        log: function(msg) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeLog', String(msg || '')); } catch(_) {}
        },
        refreshX5WebView: function(url) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeX5Action', 'refreshUrl', String(url || '')); } catch(_) {}
        },
        refreshX5Desc: function(desc) {
          try { window.flutter_inappwebview.callHandler('hikerBridgeX5Action', 'refreshDesc', String(desc || '')); } catch(_) {}
        },
        parseLazyRule: function(ruleStr) {
          try { return window.flutter_inappwebview.callHandler('hikerBridgeParseLazyRule', String(ruleStr || '')); } catch(_) { return ''; }
        },
        parseLazyRuleAsync: function(ruleStr, cbName) {
          try {
            window.flutter_inappwebview.callHandler('hikerBridgeParseLazyRule', String(ruleStr || '')).then(function(res) {
              if (typeof cbName === 'function') cbName(res);
              else if (typeof cbName === 'string' && typeof window[cbName] === 'function') window[cbName](res);
            });
          } catch(_) {}
        },
        getInternalJs: function() { return ''; },
        getCookie: function() {
          return document.cookie || '';
        },
        playVideos: function(playlistJson) {
          try {
            var str = (playlistJson === null || playlistJson === undefined)
                ? '[]'
                : ((typeof playlistJson === 'object') ? JSON.stringify(playlistJson) : String(playlistJson));
            window.flutter_inappwebview.callHandler('hikerBridgePlayVideos', str);
          } catch(_) {}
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
    final rawUrl = widget.url.trim();

    // 0. 解析 URL 或数据源内容
    InAppWebViewInitialData? initialData;
    URLRequest? initialUrlRequest;

    final extraHtml = widget.extra?['html']?.toString();

    if (_isDataOrHtml(rawUrl)) {
      final html = _extractHtmlContent(rawUrl);
      initialData = InAppWebViewInitialData(
        data: html,
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: WebUri('about:blank'),
      );
    } else if (rawUrl.startsWith('hiker://files/') || rawUrl.startsWith('file://')) {
      final localHtml = _resolveLocalFileContent(rawUrl);
      if (localHtml != null && localHtml.isNotEmpty) {
        initialData = InAppWebViewInitialData(
          data: localHtml,
          mimeType: 'text/html',
          encoding: 'utf-8',
          baseUrl: WebUri('about:blank'),
        );
      } else {
        initialUrlRequest = URLRequest(url: WebUri(rawUrl));
      }
    } else if (extraHtml != null && extraHtml.trim().isNotEmpty) {
      initialData = InAppWebViewInitialData(
        data: extraHtml.trim(),
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: WebUri('about:blank'),
      );
    } else if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      initialUrlRequest = URLRequest(url: WebUri(rawUrl));
    } else {
      // 容错兜底：若有 extra.js 则注入空页面作为执行容器，否则隐藏
      final hasExtraJs = widget.extra?['js'] != null && widget.extra!['js'].toString().trim().isNotEmpty;
      if (!hasExtraJs) {
        return const SizedBox.shrink();
      }
      initialData = InAppWebViewInitialData(
        data: '<html><head><meta charset="utf-8"></head><body></body></html>',
        mimeType: 'text/html',
        encoding: 'utf-8',
        baseUrl: WebUri('about:blank'),
      );
    }

    Widget webContent = Stack(
      children: [
        // 核心 WebView
        InAppWebView(
          initialData: initialData,
          initialUrlRequest: initialUrlRequest,
          initialUserScripts: _buildInitialUserScripts(),
          initialSettings: InAppWebViewSettings(
            userAgent: effectiveUa,
            javaScriptEnabled: true,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
            isInspectable: kDebugMode,
            allowsInlineMediaPlayback: true,
            mediaPlaybackRequiresUserGesture: false,
            verticalScrollBarEnabled: false,
            horizontalScrollBarEnabled: false,
            transparentBackground: true,
            // 关键修复：Windows 平台 WebView2 C++ 插件在处理自定义 WebResourceResponse 空流时存在空指针 Access Violation (0xc0000005) 崩溃，Windows 平台禁用请求拦截，采用 onLoadResource 纯感知
            useShouldInterceptRequest: !Platform.isWindows,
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
                if (widget.onBack != null) {
                  widget.onBack!();
                } else if (mounted) {
                  Navigator.of(context).maybePop();
                }
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgePlayVideos',
              callback: (args) {
                final raw = args.isNotEmpty ? args[0].toString() : '[]';
                _handleBridgePlayVideos(raw);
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

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeClearVar',
              callback: (args) async {
                final k = args.isNotEmpty ? args[0].toString().trim() : '';
                if (k.isNotEmpty) {
                  await AppDatabase.instance.clearVar(k);
                  final title = widget.ruleTitle?.trim();
                  if (title != null && title.isNotEmpty) {
                    await AppDatabase.instance.clearVar('$title@$k');
                  }
                }
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeLog',
              callback: (args) {
                final msg = args.isNotEmpty ? args[0].toString() : '';
                HikerDebugConsole.instance.record(
                  ruleTitle: widget.ruleTitle ?? 'X5WebView',
                  message: msg,
                );
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeX5Action',
              callback: (args) {
                final action = args.isNotEmpty ? args[0].toString() : '';
                final payload = args.length > 1 ? args[1].toString() : '';
                if (action == 'refreshUrl') {
                  HikerX5EventBus.instance.emitRefreshUrl(payload, ruleTitle: widget.ruleTitle);
                } else if (action == 'refreshDesc') {
                  HikerX5EventBus.instance.emitRefreshDesc(payload, ruleTitle: widget.ruleTitle);
                }
              },
            );

            controller.addJavaScriptHandler(
              handlerName: 'hikerBridgeParseLazyRule',
              callback: (args) async {
                final raw = args.isNotEmpty ? args[0].toString() : '';
                return await _evaluateFbaLazyRule(raw);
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

            // 1.1 注入滚动条消除样式与卡片透明度自适应
            try {
              final isCard = widget.height != null && widget.height! <= 550;
              final overflowRule = isCard ? 'overflow: hidden !important;' : '';
              await controller.evaluateJavascript(source: '''
              (function() {
                var s = document.getElementById('__dc_clean_style');
                if (!s) {
                  s = document.createElement('style');
                  s.id = '__dc_clean_style';
                  s.innerHTML = '::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; } html, body { $overflowRule background-color: transparent !important; }';
                  document.head ? document.head.appendChild(s) : document.documentElement.appendChild(s);
                }
              })();
              ''');

              // 1.2 针对内嵌卡片自适应高度探测与平滑扩展
              if (isCard) {
                final dynamic actualHeight = await controller.evaluateJavascript(source: '''
                (function() {
                  try {
                    var b = document.body, h = document.documentElement;
                    return Math.max(b ? b.scrollHeight : 0, h ? h.scrollHeight : 0);
                  } catch(_) { return 0; }
                })();
                ''');
                if (actualHeight is num && actualHeight > 0) {
                  final targetHeight = actualHeight.toDouble();
                  final curHeight = _dynamicHeight ?? widget.height ?? 0;
                  if (targetHeight > curHeight && targetHeight <= 600) {
                    if (mounted) {
                      setState(() => _dynamicHeight = targetHeight);
                    }
                  }
                }
              }
            } catch (_) {}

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
                final rawTarget = uri.toString();
                debugPrint('[HikerEmbeddedWebview] 捕获海阔动作跳转协议: $rawTarget');
                String decodedTarget = rawTarget;
                try {
                  decodedTarget = Uri.decodeComponent(rawTarget);
                } catch (_) {}

                if (decodedTarget.contains('@lazyRule=') ||
                    decodedTarget.contains('.js:') ||
                    decodedTarget.startsWith('hiker://') ||
                    decodedTarget.startsWith('select://') ||
                    decodedTarget.startsWith('input://') ||
                    decodedTarget.startsWith('confirm://') ||
                    decodedTarget.startsWith('toast://')) {
                  unawaited(_evaluateFbaLazyRule(decodedTarget));
                }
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
            if (Platform.isWindows) return null;
            final reqUrl = request.url.toString();
            if (HikerAdBlocker.instance.shouldBlock(reqUrl)) {
              return WebResourceResponse(
                contentType: 'text/plain',
                data: Uint8List(0),
                statusCode: 204,
                reasonPhrase: 'Blocked',
              );
            }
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
          Flexible(
            child: Text(
              widget.url,
              style: TextStyle(fontSize: 11, color: theme.hintColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    final shouldShowToolbar = widget.showToolbar || (widget.extra?['showToolbar'] == true);

    // 如果指定了高度或动态调整了高度，则固定容器
    final effectiveHeight = _dynamicHeight ?? widget.height;
    if (effectiveHeight != null) {
      if (effectiveHeight <= 0) return const SizedBox.shrink();
      final isCompactCard = !shouldShowToolbar && effectiveHeight <= 500;
      return Container(
        height: effectiveHeight,
        decoration: isCompactCard
            ? null
            : BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: theme.dividerColor.withOpacity(0.12),
                ),
              ),
        clipBehavior: Clip.antiAlias,
        child: shouldShowToolbar
            ? Column(
                children: [
                  miniToolbar,
                  Expanded(child: webContent),
                ],
              )
            : webContent,
      );
    }

    // 未指定高度时，充满父空间 (沉浸式全屏)
    if (!shouldShowToolbar) {
      return webContent;
    }
    return Column(
      children: [
        miniToolbar,
        Expanded(child: webContent),
      ],
    );
  }
}
