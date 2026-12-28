import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../toolkits/local_credential_vault_service.dart';
import '../toolkits/netdisk_account_store.dart';
import 'disc/disc_proxy_handler.dart';
import 'pipeline/media_pipeline_service.dart';
import 'streaming/cenc_range_proxy_service.dart';
import 'streaming/rule_dynamic_proxy_handler.dart';
import 'hiker_cenc_proxy_handler.dart';
import 'hiker_web_proxy_service.dart';
import 'hls_remux_helper.dart';
import 'local_download_live_handler.dart';
import 'local_ephemeral_html_handler.dart';
import 'local_hiker_x5_sync_handler.dart';
import 'local_media_proxy_fast_range_helper.dart';
import 'local_media_proxy_redirect_helper.dart';
import 'local_media_proxy_relay_cache.dart';
import 'local_media_proxy_router.dart';
import 'local_spider_proxy_handler.dart';
import 'm3u8_cleaner_service.dart';

/// 海阔视界脱机自治本地媒体流防盗链代理服务器
/// 核心解决：
/// 1. 移动端/TV端本地播放器加载防盗链直链报 403 Forbidden 问题
/// 2. DLNA 投屏智能电视无法携带自定义 Header（Referer/Cookie/UA）导致投屏黑屏问题
/// 3. M3U8 播放列表内相对/绝对 TS 分片 URL 动态重写与 Header 递归继承
class LocalMediaProxyService {
  static final LocalMediaProxyService instance = LocalMediaProxyService._internal();
  factory LocalMediaProxyService() => instance;
  LocalMediaProxyService._internal();

  HttpServer? _server;
  HttpClient? _directClient;
  HttpClient? _proxyClient;
  int _port = 0;
  Completer<int>? _starting;

  bool get isRunning => _server != null;
  int get port => _port;

  /// 挑战域直连白名单（C 假设，待设备 A/B 验证）：
  /// 命中这些域名时不包装本地代理，URL + headers 原样交给播放器。
  static const Set<String> directPlayHostWhitelist = <String>{
    'c.surrit.com',
    'hls-pilot.youzidj.com',
  };

  static bool isDirectPlayWhitelistedHost(String url) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    return host.isNotEmpty && directPlayHostWhitelist.contains(host);
  }

  HttpClient _getUpstreamClient({required bool direct}) {
    final existing = direct ? _directClient : _proxyClient;
    if (existing != null) return existing;
    final client = HttpClient();
    client.badCertificateCallback = (cert, host, port) => true;
    client.connectionTimeout = const Duration(seconds: 6);
    client.idleTimeout = const Duration(seconds: 30);
    client.maxConnectionsPerHost = 16;
    if (direct) {
      client.findProxy = (_) => 'DIRECT';
      _directClient = client;
    } else {
      client.findProxy = LocalMediaProxyRouter.instance.resolveProxyDirective;
      _proxyClient = client;
    }
    return client;
  }

  /// 沿上游 HTTP 3xx 重定向链计算最终有效基准 URI（确保相对路径切片指向真实边缘节点）
  static String resolveEffectiveBaseUrl(String targetUrl, List<RedirectInfo> redirects) {
    var effectiveUri = Uri.tryParse(targetUrl);
    if (effectiveUri == null) return targetUrl;
    for (final redirect in redirects) {
      try {
        effectiveUri = effectiveUri!.resolveUri(redirect.location);
      } catch (_) {}
    }
    return effectiveUri!.toString();
  }

  /// 启动本地流媒体代理服务器 (支持端口自适应与 Completer 单飞防重入)
  Future<int> start({int preferredPort = 19896}) async {
    LocalMediaProxyRouter.instance.captureOriginalSystemProxy();
    if (_server != null) return _port;
    final inFlight = _starting;
    if (inFlight != null) {
      return inFlight.future.timeout(const Duration(seconds: 5), onTimeout: () => _port);
    }

    final completer = _starting = Completer<int>();
    try {
      await NetdiskAccountStore.ensureLoaded();
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      _port = _server!.port;
      _server!.listen(_handleRequest, onError: (e) => debugPrint('[LocalMediaProxy] 代理服务错误: $e'));
      debugPrint('[LocalMediaProxy] 本地防盗链流媒体代理服务就绪: 0.0.0.0:$_port');
      if (!completer.isCompleted) completer.complete(_port);
      return _port;
    } catch (e, st) {
      if (!completer.isCompleted) completer.completeError(e, st);
      rethrow;
    } finally {
      if (identical(_starting, completer)) _starting = null;
    }
  }

  /// 停止代理服务
  Future<void> stop() async {
    _directClient?.close(force: true);
    _directClient = null;
    _proxyClient?.close(force: true);
    _proxyClient = null;
    LocalMediaProxyRouter.instance.clearCache();
    if (_server != null) {
      await _server!.close(force: true);
      _server = null;
      _port = 0;
      debugPrint('[LocalMediaProxy] 代理服务已停止');
    }
  }

  /// 获取本机非虚拟局域网 IPv4 地址 (用于 DLNA 大屏电视跨设备访问)
  Future<String> getLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (!name.contains('wsl') &&
            !name.contains('docker') &&
            !name.contains('vmware') &&
            !name.contains('vbox') &&
            !name.contains('virtual') &&
            !name.contains('tap')) {
          if (iface.addresses.isNotEmpty) {
            return iface.addresses.first.address;
          }
        }
      }
      if (interfaces.isNotEmpty && interfaces.first.addresses.isNotEmpty) {
        return interfaces.first.addresses.first.address;
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  /// 解析海阔 URL DSL 格式 (提取目标直链与防盗链 Headers)
  /// 支持格式：
  /// 1. url;{Referer@http://...&&User-Agent@...}
  /// 2. url;{"Referer":"...","User-Agent":"..."}
  /// 3. url@Referer=...&User-Agent=...
  MapEntry<String, Map<String, String>> parseHikerUrl(String rawUrl) {
    String cleanUrl = rawUrl.trim();
    final Map<String, String> headers = {};

    if (cleanUrl.contains(';{') && cleanUrl.endsWith('}')) {
      final splitIdx = cleanUrl.indexOf(';{');
      final target = cleanUrl.substring(0, splitIdx).trim();
      final headerStr = cleanUrl.substring(splitIdx + 2, cleanUrl.length - 1).trim();

      if (headerStr.contains('@')) {
        // 海阔标准 Key@Value&&Key2@Value2 格式
        final parts = headerStr.split('&&');
        for (final p in parts) {
          final atIdx = p.indexOf('@');
          if (atIdx > 0) {
            final k = p.substring(0, atIdx).trim();
            final v = p.substring(atIdx + 1).trim();
            headers[k] = v;
          }
        }
      } else {
        // 标准 JSON 格式
        try {
          final Map<String, dynamic> parsed = jsonDecode('{$headerStr}');
          parsed.forEach((k, v) => headers[k] = v.toString());
        } catch (_) {}
      }
      return MapEntry(target, headers);
    }

    if (cleanUrl.contains(';') && !cleanUrl.contains('://')) {
      return MapEntry(cleanUrl, headers);
    }

    return MapEntry(cleanUrl, headers);
  }

  /// 构建防盗链代理 URL
  /// [forLan]: true 时使用局域网 IP（供 DLNA 智能电视播放），false 时使用 127.0.0.1（本地播放器播放）
  Future<String> buildProxyUrl(
    String rawUrl, {
    Map<String, String>? extraHeaders,
    bool forLan = false,
    int? fastThreads,
  }) async {
    if (!isRunning) {
      await start();
    }

    final parsed = parseHikerUrl(rawUrl);
    final targetUrl = LocalMediaProxyFastRangeHelper.stripFastPlayTags(parsed.key);
    final mergedHeaders = Map<String, String>.from(parsed.value);
    if (extraHeaders != null) {
      mergedHeaders.addAll(extraHeaders);
    }

    final host = forLan ? await getLanIp() : '127.0.0.1';
    final queryParams = <String, String>{
      'url': targetUrl,
    };

    if (mergedHeaders.isNotEmpty) {
      queryParams['headers'] = jsonEncode(mergedHeaders);
    }
    if (fastThreads != null && fastThreads > 1) {
      queryParams['fast_threads'] = fastThreads.clamp(
        LocalMediaProxyFastRangeHelper.minThreads,
        LocalMediaProxyFastRangeHelper.maxThreads,
      ).toString();
    }

    final uri = Uri(
      scheme: 'http',
      host: host,
      port: _port,
      path: '/proxy',
      queryParameters: queryParams,
    );

    return uri.toString();
  }

  /// 探测远端 TS 分片前部字节（复用代理连接池与重定向守卫，供广告预判与实时探测共用）
  Future<Uint8List?> fetchSegmentHead(
    String segUrl, {
    Map<String, String>? headers,
    Duration timeout = const Duration(milliseconds: 1400),
  }) async {
    final segUri = Uri.tryParse(segUrl);
    if (segUri == null || !segUri.hasScheme) return null;
    final reqHeaders = headers ?? const <String, String>{};
    final out = await LocalMediaProxyRouter.instance.openAdaptive<Uint8List?>(
      uri: segUri,
      open: ({required direct}) => LocalMediaProxyRedirectHelper.fetchSegmentHead(
        client: _getUpstreamClient(direct: direct),
        uri: segUri,
        headers: reqHeaders,
        timeout: timeout,
      ),
      statusCodeOf: (b) => b != null ? HttpStatus.ok : HttpStatus.badGateway,
      discardResponse: (_) {},
    );
    return out.response;
  }

  /// 内部请求调度器
  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (await LocalHikerX5SyncHandler.tryHandle(request)) return;
      if (await LocalEphemeralHtmlHandler.tryHandle(request)) return;
      if (await LocalDownloadLiveHandler.tryHandle(request, _port)) return;
      if (await LocalSpiderProxyHandler.tryHandle(request)) return;
      if (await DiscProxyHandler.tryHandle(request, _port)) return;
      final path = request.uri.path;
      if (path.startsWith('/cached-m3u8/')) {
        final key = path.substring('/cached-m3u8/'.length).replaceAll('.m3u8', '');
        final playlist = M3u8CleanerService.instance.getPlaylistByKey(key);
        if (playlist == null) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set('Access-Control-Allow-Origin', '*');
        request.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/vnd.apple.mpegurl; charset=utf-8',
        );
        request.response.write(playlist);
        await request.response.close();
        return;
      }

      if (path == '/cenc') { await CencRangeProxyService.handleRequest(request, _getUpstreamClient(direct: true)); return; }
      if (path.startsWith('/proxy-js/')) { await RuleDynamicProxyHandler.handleRequest(request); return; }

      if (path != '/proxy') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      if (request.uri.queryParameters.containsKey('dm')) {
        await HikerCencProxyHandler.handleDanmaku(request);
        return;
      }
      if (request.uri.queryParameters.containsKey('k') &&
          request.uri.queryParameters.containsKey('u')) {
        await CencRangeProxyService.handleRequest(request, _getUpstreamClient(direct: true));
        return;
      }

      final targetUrl = request.uri.queryParameters['url'];
      if (targetUrl == null || targetUrl.isEmpty) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Missing target url');
        await request.response.close();
        return;
      }

      // 提取待注入的自定义请求头，并叠加本机凭据池动态规则、网盘账号及已注册的 WebProxyRule 请求头
      if (!NetdiskAccountStore.hasLoadedMemoryCache) {
        await NetdiskAccountStore.ensureLoaded();
      }
      final Map<String, String> requestHeaders = {};
      final vaultHeaders = LocalCredentialVaultService.matchStreamHeadersSync(targetUrl);
      if (vaultHeaders.isNotEmpty) {
        requestHeaders.addAll(vaultHeaders);
      }
      final cloudHeaders = NetdiskAccountStore.matchCloudStreamHeadersSync(targetUrl);
      if (cloudHeaders.isNotEmpty) {
        cloudHeaders.forEach((k, v) => requestHeaders.putIfAbsent(k, () => v));
      }
      final matchedProxyRule = HikerWebProxyService.instance.matchUrl(targetUrl);
      if (matchedProxyRule != null && matchedProxyRule.headers.isNotEmpty) {
        requestHeaders.addAll(matchedProxyRule.headers);
      }
      final rawHeaders = request.uri.queryParameters['headers'];
      if (rawHeaders != null && rawHeaders.isNotEmpty) {
        try {
          final Map<String, dynamic> parsed = jsonDecode(rawHeaders);
          parsed.forEach((k, v) => requestHeaders[k] = v.toString());
        } catch (_) {}
      }

      final targetUri = Uri.tryParse(targetUrl);
      if (targetUri == null || !targetUri.hasScheme) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Invalid target url');
        await request.response.close();
        return;
      }
      if (targetUri.host.isNotEmpty) {
        final bridgedCookie = HybridCookieBridge.instance.getMergedCookieForHost(
          targetUri.host,
          ruleTitle: request.uri.queryParameters['rule'],
        );
        if (bridgedCookie.isNotEmpty) {
          final cookieKey = requestHeaders.keys.firstWhere(
            (k) => k.toLowerCase() == 'cookie',
            orElse: () => 'Cookie',
          );
          final existing = requestHeaders[cookieKey] ?? '';
          // 规则 headers 里的 Cookie 可能是旧会话快照；CookieBridge 最新 Set-Cookie 必须优先。
          requestHeaders[cookieKey] =
              HybridCookieBridge.mergeCookies(existing, bridgedCookie);
        }
      }
      final looksLikeM3u8Target = targetUrl.toLowerCase().contains('.m3u8');
      final lowerHost = targetUri.host.toLowerCase();
      final curUa = requestHeaders['User-Agent'] ?? requestHeaders['user-agent'] ?? '';
      if (curUa == 'LogStatistic' && (lowerHost.contains('.drive.quark.cn') || lowerHost.contains('.drive.uc.cn'))) {
        requestHeaders.removeWhere((k, _) => k.toLowerCase() == 'referer');
      }
      final activePlan = await MediaPipelineService.resolvePlan(explicitParam: request.uri.queryParameters['pipe'], targetUrl: targetUrl, headers: requestHeaders, ruleTitle: request.uri.queryParameters['rule']);
      final fastThreads = activePlan != null ? 0 : (int.tryParse(request.uri.queryParameters['fast_threads'] ?? '') ?? 0);
      Future<({HttpClientResponse response, Uri finalUri})> openUpstream({
        required bool direct,
        String? overrideRange,
      }) async {
        final client = _getUpstreamClient(direct: direct);
        final rawRange = looksLikeM3u8Target ? null : (overrideRange ?? request.headers.value(HttpHeaders.rangeHeader));
        final clientRange = activePlan != null ? MediaPipelineService.computeUpstreamRange(activePlan, rawRange) : rawRange;
        final redirected = await LocalMediaProxyRedirectHelper.openWithManualRedirects(
          client: client,
          initialUri: targetUri,
          requestHeaders: requestHeaders,
          rangeHeader: clientRange,
        );
        final lastUri = redirected.visitedUris.isNotEmpty ? redirected.visitedUris.last : targetUri;
        return (response: redirected.response, finalUri: lastUri);
      }

      Future<({HttpClientResponse response, Uri finalUri})> openWithFallback({String? overrideRange}) async {
        final out = await HlsRemuxHelper.openWithQuark412Fallback(
          targetUri: targetUri,
          requestHeaders: requestHeaders,
          open: () => LocalMediaProxyRouter.instance.openAdaptive<({HttpClientResponse response, Uri finalUri})>(
            uri: targetUri,
            open: ({required direct}) => openUpstream(direct: direct, overrideRange: overrideRange),
            statusCodeOf: (o) => o.response.statusCode,
            discardResponse: (o) => unawaited(o.response.drain<void>().catchError((_) {})),
          ),
          statusCodeOf: (o) => o.response.response.statusCode,
          discard: (o) => unawaited(o.response.response.drain<void>().catchError((_) {})),
        );
        final effectiveHost = out.response.finalUri.host.toLowerCase();
        if (effectiveHost.isNotEmpty &&
            effectiveHost != targetUri.host.toLowerCase() &&
            out.response.response.statusCode >= 200 &&
            out.response.response.statusCode < 400) {
          LocalMediaProxyRouter.instance.rememberHostRoute(effectiveHost, useProxy: out.usedProxy);
        }
        return out.response;
      }

      if (request.method == 'GET' && fastThreads > 1 && !looksLikeM3u8Target) {
        await LocalMediaProxyFastRangeHelper.serveFastRangeStream(
          clientReq: request,
          threads: fastThreads,
          openChunk: (rangeHeader) async => (await openWithFallback(overrideRange: rangeHeader)).response,
        );
        return;
      }

      Future<Uint8List?> probeSegmentHead(String segUrl) =>
          fetchSegmentHead(segUrl, headers: requestHeaders);

      if (request.method == 'GET' && fastThreads == 0) {
        final explicitPng2Ts = (matchedProxyRule?.png2Ts == true) || request.uri.queryParameters['png2ts'] == '1';
        final relayHit = explicitPng2Ts ? null : LocalMediaProxyRelayCache.take(targetUrl);
        if (relayHit != null) {
          final isRelayM3u8 = looksLikeM3u8Target || relayHit.contentType.toLowerCase().contains('mpegurl');
          if (isRelayM3u8) {
            await LocalMediaProxyRedirectHelper.writeRewrittenM3u8Response(
              request: request,
              rawBody: utf8.decode(relayHit.bytes, allowMalformed: true),
              baseUrl: targetUrl,
              fallbackPort: _port,
              rawHeaders: rawHeaders,
              probeSegmentHead: probeSegmentHead,
            );
          } else {
            await LocalMediaProxyRelayCache.serveHttpHit(request, relayHit);
          }
          return;
        }
      }

      var openResult = await openWithFallback();
      var remoteRes = openResult.response;
      // 首跳始终使用规则原始 headers。仅当 x-tengine-error 明确为 Referer ACL 拦截
      // （如 toutiaovod 报 403 denied by Referer ACL）时，才降级剥离 Referer/Origin 重试一次，
      // 避免普通 403 / 泛 referer 报错把防盗链源的正确 header 摘掉。
      if (remoteRes.statusCode == HttpStatus.forbidden) {
        final cdnErr = (remoteRes.headers.value('x-tengine-error') ?? '').toLowerCase();
        final isRefererAcl = cdnErr.contains('referer acl') || cdnErr.contains('denied by referer');
        final hasRefOrOrigin = requestHeaders.keys.any((k) => const {'referer', 'origin'}.contains(k.toLowerCase()));
        if (hasRefOrOrigin && isRefererAcl) {
          unawaited(remoteRes.drain<void>().catchError((_) {}));
          requestHeaders.removeWhere((k, _) => const {'referer', 'origin'}.contains(k.toLowerCase()));
          debugPrint('[LocalMediaProxy] 命中 Referer ACL 403，剥离 Referer/Origin 重试 | url=$targetUrl');
          openResult = await openWithFallback();
          remoteRes = openResult.response;
        }
      }
      final effectiveBaseUrl = remoteRes.redirects.isNotEmpty
          ? resolveEffectiveBaseUrl(targetUrl, remoteRes.redirects)
          : openResult.finalUri.toString();
      if (remoteRes.statusCode >= 400) {
        final cdnErr = remoteRes.headers.value('x-tengine-error') ?? '';
        final detail = cdnErr.isNotEmpty ? ' ($cdnErr)' : '';
        debugPrint('[LocalMediaProxy] 上游响应异常: ${remoteRes.statusCode}$detail | url=$targetUrl');
      }
      final contentType = remoteRes.headers.contentType?.toString().toLowerCase() ?? '';
      final isM3u8 = targetUrl.toLowerCase().contains('.m3u8') ||
          effectiveBaseUrl.toLowerCase().contains('.m3u8') ||
          contentType.contains('mpegurl') ||
          contentType.contains('application/x-mpegurl');

      final needPng2Ts = HlsRemuxHelper.shouldAutoStripFakeImage(
        explicitPng2Ts: (matchedProxyRule?.png2Ts == true) || request.uri.queryParameters['png2ts'] == '1',
        targetUrl: targetUrl,
        contentType: contentType,
      );
      if (needPng2Ts && !isM3u8 && remoteRes.statusCode == HttpStatus.ok) {
        final rawBytes = await LocalMediaProxyRedirectHelper.readBoundedStream(
          remoteRes,
          maxBytes: 32 * 1024 * 1024,
          timeout: const Duration(seconds: 15),
        );
        final tsBytes = HikerWebProxyService.stripFakeImageHeaderToTs(rawBytes);
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp2t');
        request.response.headers.set(HttpHeaders.contentLengthHeader, tsBytes.length.toString());
        request.response.headers.set('Access-Control-Allow-Origin', '*');
        request.response.headers.set('Access-Control-Allow-Headers', '*');
        request.response.add(tsBytes);
        await request.response.close();
        return;
      }
      if (isM3u8 && (remoteRes.statusCode == HttpStatus.ok || remoteRes.statusCode == HttpStatus.partialContent)) {
        final rawBytes = await LocalMediaProxyRedirectHelper.readBoundedStream(remoteRes, maxBytes: 8 * 1024 * 1024, timeout: const Duration(seconds: 12));
        final rawBody = utf8.decode(rawBytes, allowMalformed: true);
        await LocalMediaProxyRedirectHelper.writeRewrittenM3u8Response(request: request, rawBody: rawBody, baseUrl: effectiveBaseUrl, fallbackPort: _port, rawHeaders: rawHeaders, probeSegmentHead: probeSegmentHead);
      } else if (activePlan != null && !isM3u8 && (remoteRes.statusCode == HttpStatus.ok || remoteRes.statusCode == HttpStatus.partialContent)) {
        await MediaPipelineService.pipeHttpResponse(upstream: remoteRes, clientReq: request, plan: activePlan, clientRange: request.headers.value(HttpHeaders.rangeHeader));
      } else {
        await LocalMediaProxyRedirectHelper.pipeWithBackpressure(remoteRes, request);
      }
    } catch (e) {
      debugPrint('[LocalMediaProxy] 代理转发异常: $e');
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write('Proxy error: $e');
        await request.response.close();
      } catch (_) {}
    }
  }
}
