import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../engine/hiker_network_bridge.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'service/headless_webview_fetcher.dart';

/// 无头 WebView 渲染抓取与多维媒体流嗅探引擎
///
/// 具备三层联合嗅探（XHR/Fetch Hook + Performance/DOM + Native 请求拦截）、
/// 广告与探针流过滤、清晰度优先级打分以及跨域播放防盗链头自动构造能力。
class HeadlessMediaSniffer {
  HeadlessMediaSniffer._();

  static final RegExp _probeOrAdReg = RegExp(
    r'(?:speed_?test|probe|stat_|beacon|ping|test_speed|check_stream|blank\.mp4|doubleclick\.net|googlesyndication\.com|googleadservices\.com|pos\.baidu\.com|cpro\.baidu\.com|tanx\.com|miaozhen\.com|admaster\.com\.cn|\/(?:ad|ads|advert|preroll|pre[-_]?roll|midroll|postroll|guanggao|sponsor|ad[-_]?video|advideo|adplay)(?:\/|[?#._-]|$)|[?&](?:ad_type|adid|ad_id|ad_|preroll)=|promo_video)',
    caseSensitive: false,
  );

  static bool isProbeOrAdUrl(String url) {
    final trimmed = url.trim();
    return trimmed.isEmpty || _probeOrAdReg.hasMatch(trimmed);
  }

  static final RegExp _streamPatternReg = RegExp(
    r'(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm|\.mpd)(?:$|[?#&])',
    caseSensitive: false,
  );

  static final RegExp _nestedParamReg = RegExp(
    r'[?&](?:url|play|playurl|video|media|file|src|target)=((?:https?%3A%2F%2F|https?:\/\/)[^&]+)',
    caseSensitive: false,
  );

  /// 注入页面内的 XHR / Fetch 实时网络嗅探 Hook
  static const String xhrFetchHookJs = r'''
    (() => {
      if (window.__dcSniffHooked) return;
      window.__dcSniffHooked = true;
      window._xhrCapturedUrls = window._xhrCapturedUrls || [];
      const record = (u) => {
        try {
          if (typeof u === 'string' && u.length > 8 && window._xhrCapturedUrls.length < 256) {
            window._xhrCapturedUrls.push(u);
          }
        } catch (_) {}
      };
      if (typeof window.fetch === 'function') {
        const origFetch = window.fetch;
        window.fetch = function(input, init) {
          record(typeof input === 'string' ? input : (input && input.url));
          return origFetch.apply(this, arguments);
        };
      }
      if (window.XMLHttpRequest && window.XMLHttpRequest.prototype) {
        const origOpen = window.XMLHttpRequest.prototype.open;
        window.XMLHttpRequest.prototype.open = function(method, url) {
          record(url);
          return origOpen.apply(this, arguments);
        };
      }
    })();
  ''';

  static const String _mediaCollectCheckJs = r'''
    (() => {
      const streams = [];
      function collect(w) {
        try {
          if (!w) return;
          if (w.document) {
            for (const video of w.document.querySelectorAll('video, video source')) {
              streams.push(video.currentSrc || video.src || '');
              try { video.muted = true; video.play?.(); } catch(_) {}
            }
            const btn = w.document.querySelector('.dplayer-play-icon, .vjs-big-play-button, .play-button, .btn-play-trigger, .fed-play-btns, [class*="play-btn"], #play-btn');
            if (btn) try { btn.click(); } catch(_) {}
          }
          if (w.player_aaaa && w.player_aaaa.url) streams.push(w.player_aaaa.url);
          if (w.player_data && w.player_data.url) streams.push(w.player_data.url);
          if (w.MacPlayer && w.MacPlayer.PlayUrl) streams.push(w.MacPlayer.PlayUrl);
          if (w.performance && typeof w.performance.getEntriesByType === 'function') {
            streams.push(...w.performance.getEntriesByType('resource').map(r => r.name));
          }
          if (w.frames && w.frames.length) {
            for (let i = 0; i < w.frames.length; i++) collect(w.frames[i]);
          }
        } catch (_) {}
      }
      collect(window);
      streams.push(...(window._capturedUrls || []));
      streams.push(...(window._xhrCapturedUrls || []));
      const filtered = streams.filter(u => typeof u === 'string' && u.trim().length > 0);
      return filtered.length > 0 ? filtered : null;
    })()
  ''';

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) {
    final value = int.tryParse(options['timeout']?.toString() ?? '');
    return Duration(milliseconds: value != null && value >= 1000 && value <= 30000 ? value : 12000);
  }

  /// 安全提取并归一化最终生效的 User-Agent（将 mobile/pc 等海阔别名转换为真实 UA，严禁传入字面量 "mobile"）
  static String resolveEffectiveUserAgent(
    Map<String, dynamic> options,
    Map<String, String> headers, {
    String? fallbackUa,
  }) {
    final normalizedHeaders = {
      for (final entry in headers.entries) entry.key.toLowerCase(): entry.value,
    };
    final headerUa = normalizedHeaders['user-agent'] ?? normalizedHeaders['ua'];
    final candidate = (options['ua'] ?? headerUa ?? fallbackUa)?.toString().trim() ?? '';
    if (candidate.isEmpty) return AppHttpClient.defaultUa;
    switch (candidate.toLowerCase()) {
      case 'mobile':
      case 'mobile_ua':
      case 'phone':
      case 'android':
      case 'system':
      case 'auto':
      case 'default':
        return AppHttpClient.defaultUa;
      case 'pc':
      case 'pc_ua':
      case 'desktop':
      case 'windows':
        return AppHttpClient.defaultDesktopUa;
      default:
        return candidate;
    }
  }

  /// 递归解包播放器代理参数并按优先级选出最优正片媒体流
  static String? pickBestMediaStream(Iterable<String> rawCandidates) {
    final expanded = <String>[];
    final seen = <String>{};

    void addIfValid(String url) {
      final clean = url.trim();
      if (clean.isNotEmpty && seen.add(clean)) expanded.add(clean);
    }

    for (final raw in rawCandidates) {
      final nested = _extractNestedStreamUrl(raw);
      if (nested != null) {
        addIfValid(nested);
      } else {
        addIfValid(raw);
      }
    }

    String? bestUrl;
    int bestScore = -1;

    for (final candidate in expanded) {
      final score = _scoreMediaStream(candidate);
      if (score > bestScore) {
        bestScore = score;
        bestUrl = candidate;
      }
    }
    return bestScore > 0 ? bestUrl : null;
  }

  static String? _extractNestedStreamUrl(String raw) {
    String cur = raw.trim();
    for (int d = 0; d < 3; d++) {
      final match = _nestedParamReg.firstMatch(cur);
      if (match == null || match.group(1) == null) break;
      try {
        final dec = Uri.decodeComponent(match.group(1)!).trim();
        if (_streamPatternReg.hasMatch(dec)) {
          cur = dec;
          continue;
        }
      } catch (_) {}
      break;
    }
    return cur != raw.trim() ? cur : null;
  }

  static int _scoreMediaStream(String url) {
    if (_probeOrAdReg.hasMatch(url)) return -1;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || !const {'http', 'https'}.contains(uri.scheme.toLowerCase())) {
      return -1;
    }
    final pathHit = _streamPatternReg.hasMatch(uri.path);
    final queryHit = uri.hasQuery && _streamPatternReg.hasMatch('?${uri.query}');
    if (!pathHit && !queryHit && !_streamPatternReg.hasMatch(url)) return -1;

    final lower = url.toLowerCase();
    int score = pathHit ? 25 : 5;
    if (lower.contains('.m3u8') || lower.contains('/hls/') || lower.contains('getm3u8')) {
      score += 50;
      if (lower.contains('master') || lower.contains('index')) score += 10;
    } else if (lower.contains('.mpd')) {
      score += 45;
    } else if (lower.contains('.mp4') || lower.contains('.mkv')) {
      score += 35;
    } else if (lower.contains('.flv') || lower.contains('.webm')) {
      score += 25;
    }
    if (lower.contains('1080') || lower.contains('4k') || lower.contains('2160')) score += 8;
    if (lower.contains('preview') || lower.contains('sample')) score -= 20;
    return score;
  }

  /// 构造媒体直链播放请求头（跨域剥离页面站敏感凭据、支持目标流自有 Cookie 并自动维护 Referer / Origin / UA）
  static Map<String, String> buildPlaybackHeaders({
    required Uri streamUri,
    required Uri? pageUri,
    required Map<String, String> baseHeaders,
    required String pageUrl,
    required String cookie,
    String? streamCookie,
  }) {
    final requestHeaders = <String, String>{...baseHeaders};
    final isSameOrigin = pageUri != null && pageUri.origin == streamUri.origin;
    if (pageUri != null && !isSameOrigin) {
      requestHeaders.removeWhere(
        (key, _) => const {'cookie', 'authorization', 'host'}.contains(key.toLowerCase()),
      );
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      requestHeaders['User-Agent'] = AppHttpClient.defaultUa;
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'referer') && pageUri != null) {
      requestHeaders['Referer'] = isSameOrigin ? pageUrl : '${pageUri.origin}/';
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'origin') && pageUri != null) {
      requestHeaders['Origin'] = pageUri.origin;
    }
    final effectiveCookie = isSameOrigin
        ? (cookie.isNotEmpty ? cookie : (streamCookie ?? ''))
        : (streamCookie ?? '');
    if (effectiveCookie.isNotEmpty && !requestHeaders.keys.any((k) => k.toLowerCase() == 'cookie')) {
      requestHeaders['Cookie'] = effectiveCookie;
    }
    return requestHeaders;
  }

  /// 使用无头 WebView 加载目标页并读取渲染源码或 checkJs 求值结果
  static Future<({String html, String url, String cookie})> fetchCodeByWebView(
    String rawUrl,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) async {
    const empty = (html: '', url: '', cookie: '');
    final target = AppHttpClient.parseHikerUrl(
      rawUrl.trim().replaceFirst(RegExp(r'^webview://', caseSensitive: false), ''),
    );
    final url = Uri.tryParse(target.url);
    if (url == null || !const {'http', 'https'}.contains(url.scheme) || url.host.isEmpty) {
      return empty;
    }
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows)) {
      throw UnsupportedError('当前平台没有无头 WebView');
    }

    final headerOption = options['headers'] ?? options['header'];
    final headers = <String, String>{
      for (final entry in target.headers.entries) entry.key: entry.value.toString(),
      if (headerOption is Map)
        for (final entry in headerOption.entries) entry.key.toString(): entry.value.toString(),
    };
    final effectiveUa = resolveEffectiveUserAgent(options, headers, fallbackUa: fallbackUa);
    final blockers = HeadlessWebViewFetcher.buildContentBlockers(options);
    final cleanPrefix = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);
    final initJs = options['js']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final checkJs = options['checkJs']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final resources = <String>{};
    final completion = Completer<({String html, String url, String cookie})>();
    Timer? probe;
    bool reading = false;

    void finishEmpty() {
      if (!completion.isCompleted) completion.complete(empty);
    }

    Future<void> read(InAppWebViewController controller, WebUri? targetUri) async {
      if (reading || completion.isCompleted) return;
      reading = true;
      try {
        final html = await _evaluatePageResult(controller, checkJs, resources);
        if (completion.isCompleted || html.isEmpty) return;

        final current = await controller.getUrl() ?? targetUri ?? WebUri(url.toString());
        final cookie = await _readCookiesSafe(current);
        if (completion.isCompleted) return;
        if (cookie.isNotEmpty && current.host.isNotEmpty) {
          HikerNetworkBridge.setCookieForDomain(current.host, cookie);
        }
        completion.complete((html: html, url: current.toString(), cookie: cookie));
      } catch (error) {
        debugPrint('[HeadlessMediaSniffer] 规则 WebView 读取失败: $error');
      } finally {
        reading = false;
      }
    }

    final view = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url.toString()), headers: headers),
      initialSettings: InAppWebViewSettings(
        userAgent: effectiveUa,
        javaScriptEnabled: true,
        useOnLoadResource: checkJs.isNotEmpty,
        useShouldInterceptRequest: !Platform.isWindows && options['observeMediaRequests'] == true,
        mediaPlaybackRequiresUserGesture: options['allowMediaAutoplay'] != true,
        allowsInlineMediaPlayback: true,
        contentBlockers: blockers,
      ),
      onLoadStart: (controller, __) {
        probe?.cancel();
        probe = null;
        resources.clear();
        if (options['observeMediaRequests'] == true) {
          unawaited(controller.evaluateJavascript(source: xhrFetchHookJs).catchError((_) {}));
        }
      },
      shouldInterceptRequest: (_, request) async {
        final resourceUrl = request.url.toString();
        if (options['observeMediaRequests'] == true &&
            resources.length < 256 &&
            isMediaStream(resourceUrl)) {
          resources.add(resourceUrl);
        }
        return null;
      },
      onLoadResource: (_, resource) {
        final resourceUrl = resource.url?.toString();
        if (resources.length < 256 && resourceUrl != null) resources.add(resourceUrl);
      },
      onLoadStop: (controller, targetUri) async {
        if (completion.isCompleted) return;
        if (options['observeMediaRequests'] == true) {
          try {
            await controller.evaluateJavascript(source: xhrFetchHookJs);
          } catch (_) {}
        }
        if (initJs.trim().isNotEmpty) {
          try {
            await controller.evaluateJavascript(source: initJs);
          } catch (error) {
            debugPrint('[HeadlessMediaSniffer] WebView js: $error');
          }
        }
        await read(controller, targetUri);
        if (!completion.isCompleted && checkJs.isNotEmpty) {
          probe?.cancel();
          probe = Timer.periodic(const Duration(milliseconds: 250), (_) {
            unawaited(read(controller, targetUri));
          });
        }
      },
      shouldOverrideUrlLoading: (_, navigationAction) async {
        final uri = navigationAction.request.url;
        if (uri != null) {
          final scheme = uri.scheme.toLowerCase();
          if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'data') {
            debugPrint('[HeadlessMediaSniffer] 拦截恶意协议跳转: $uri');
            return NavigationActionPolicy.CANCEL;
          }
        }
        return NavigationActionPolicy.ALLOW;
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true) {
          debugPrint('[HeadlessMediaSniffer] 规则 WebView 导航失败: ${error.description}');
          finishEmpty();
        }
      },
    );

    final timeout = Timer(ruleWebViewTimeout(options), finishEmpty);
    unawaited(cancelled.then((_) => finishEmpty()));
    try {
      unawaited(view.run().catchError((Object error, StackTrace stack) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }));
      return await completion.future;
    } finally {
      timeout.cancel();
      probe?.cancel();
      try {
        await view.dispose().timeout(const Duration(seconds: 2));
      } catch (error) {
        debugPrint('[HeadlessMediaSniffer] 规则 WebView 释放失败: $error');
      }
    }
  }

  /// 静默无头嗅探网页真实音视频播放直链
  static Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
  }) async {
    final result = await fetchCodeByWebView(
      targetUrl,
      {
        'headers': headers,
        'timeout': 12000,
        'allowMediaAutoplay': true,
        'observeMediaRequests': true,
        'blockStaticAssets': true,
        'checkJs': _mediaCollectCheckJs,
      },
      cancelled: cancelled,
    );

    final candidates = <String>[];
    try {
      final decoded = jsonDecode(result.html);
      if (decoded is List) {
        candidates.addAll(decoded.map((e) => e.toString()));
      } else if (result.html.startsWith('http')) {
        candidates.add(result.html);
      }
    } catch (_) {
      if (result.html.startsWith('http')) candidates.add(result.html);
    }

    final bestUrl = pickBestMediaStream(candidates);
    if (bestUrl == null) return null;
    final stream = Uri.tryParse(bestUrl);
    if (stream == null) return null;

    final requestHeaders = buildPlaybackHeaders(
      streamUri: stream,
      pageUri: Uri.tryParse(result.url),
      baseHeaders: headers,
      pageUrl: result.url,
      cookie: result.cookie,
    );
    return (url: stream.toString(), headers: requestHeaders);
  }

  static bool isMediaStream(String url) => HikerActionParser.parseMediaNavigation(url) != null;

  static Future<String> _evaluatePageResult(
    InAppWebViewController controller,
    String checkJs,
    Set<String> resources,
  ) async {
    String html = '';
    if (checkJs.trim().isNotEmpty) {
      final checkResult = await controller.evaluateJavascript(source: '''
        (() => {
          window._capturedUrls = ${jsonEncode(resources.toList())};
          const source = ${jsonEncode(checkJs)};
          try {
            let value;
            try { value = (0, eval)(source); }
            catch (_) { value = new Function(source)(); }
            if (typeof value === 'function') value = value();
            return value == null ? null : value;
          } catch (_) { return null; }
        })()
      ''');
      if (checkResult == null ||
          checkResult == false ||
          checkResult == '' ||
          checkResult == 'false' ||
          checkResult == 'undefined' ||
          (checkResult is List && checkResult.isEmpty)) {
        return '';
      }
      if (checkResult != true && checkResult != 'true') {
        html = checkResult is String ? checkResult : jsonEncode(checkResult);
      }
    }
    if (html.isEmpty) {
      final rendered = await controller.evaluateJavascript(
        source: 'document.documentElement && document.documentElement.outerHTML',
      );
      if (rendered is String) html = rendered;
    }
    return html;
  }

  static Future<String> _readCookiesSafe(WebUri current) async {
    if (Platform.isWindows) return '';
    try {
      final cookies = await CookieManager.instance().getCookies(url: current);
      return cookies.map((item) => '${item.name}=${item.value}').join('; ');
    } catch (_) {
      return '';
    }
  }
}
