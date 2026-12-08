import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../router/parser/hiker_action_models.dart';
import '../toolkits/local_credential_vault_service.dart';
import '../toolkits/netdisk_account_store.dart';
import 'hiker_cenc_proxy_handler.dart';
import 'hiker_web_proxy_service.dart';
import 'hls_remux_helper.dart';
import 'local_download_live_handler.dart';
import 'local_ephemeral_html_handler.dart';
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

  HttpClient _getUpstreamClient({required bool direct}) {
    final existing = direct ? _directClient : _proxyClient;
    if (existing != null) return existing;
    final client = HttpClient();
    client.badCertificateCallback = (cert, host, port) => true;
    client.connectionTimeout = const Duration(seconds: 8);
    client.idleTimeout = const Duration(seconds: 15);
    client.maxConnectionsPerHost = 12;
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
    var effectiveUri = Uri.parse(targetUrl);
    for (final redirect in redirects) {
      effectiveUri = effectiveUri.resolveUri(redirect.location);
    }
    return effectiveUri.toString();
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
  }) async {
    if (!isRunning) {
      await start();
    }

    final parsed = parseHikerUrl(rawUrl);
    final targetUrl = parsed.key;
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

    final uri = Uri(
      scheme: 'http',
      host: host,
      port: _port,
      path: '/proxy',
      queryParameters: queryParams,
    );

    return uri.toString();
  }

  /// 内部请求调度器
  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (await LocalEphemeralHtmlHandler.tryHandle(request)) return;
      if (await LocalDownloadLiveHandler.tryHandle(request, _port)) return;
      if (await LocalSpiderProxyHandler.tryHandle(request)) return;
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

      if (path != '/proxy') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      if (request.uri.queryParameters.containsKey('dm')) {
        await HikerCencProxyHandler.handleDanmaku(request);
        return;
      }
      if (request.uri.queryParameters.containsKey('rg') &&
          request.uri.queryParameters.containsKey('k')) {
        await HikerCencProxyHandler.handleCencVideo(request, _getUpstreamClient(direct: true));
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

      final targetUri = Uri.parse(targetUrl);
      if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'cookie') &&
          targetUri.host.isNotEmpty) {
        final bridgedCookie = HybridCookieBridge.instance
            .getMergedCookieForHost(targetUri.host);
        if (bridgedCookie.isNotEmpty) {
          requestHeaders['Cookie'] = bridgedCookie;
        }
      }
      final looksLikeM3u8Target = targetUrl.toLowerCase().contains('.m3u8');
      Future<HttpClientResponse> openUpstream({required bool direct}) async {
        final client = _getUpstreamClient(direct: direct);
        final remoteReq = await client.getUrl(targetUri);
        requestHeaders.forEach((k, v) {
          final safeVal = sanitizeHikerHeaderValue(v);
          if (safeVal.isNotEmpty && isSafeHttpHeaderValue(safeVal)) {
            try { remoteReq.headers.set(k, safeVal); } catch (_) {}
          }
        });
        if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          remoteReq.headers.set(
            HttpHeaders.userAgentHeader,
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
          );
        }
        final clientRange = looksLikeM3u8Target ? null : request.headers.value(HttpHeaders.rangeHeader);
        if (clientRange != null) remoteReq.headers.set(HttpHeaders.rangeHeader, clientRange);
        return remoteReq.close().timeout(const Duration(seconds: 15));
      }

      final outcome = await HlsRemuxHelper.openWithTransientRetry(
        open: () => LocalMediaProxyRouter.instance.openAdaptive<HttpClientResponse>(
          uri: targetUri,
          open: openUpstream,
          statusCodeOf: (r) => r.statusCode,
          discardResponse: (r) => unawaited(r.drain<void>().catchError((_) {})),
        ),
        statusCodeOf: (o) => o.response.statusCode,
        discard: (o) => unawaited(o.response.drain<void>().catchError((_) {})),
      );
      final remoteRes = outcome.response;
      final effectiveBaseUrl = resolveEffectiveBaseUrl(targetUrl, remoteRes.redirects);
      final effectiveHost = Uri.tryParse(effectiveBaseUrl)?.host.toLowerCase() ?? '';
      if (effectiveHost.isNotEmpty &&
          effectiveHost != targetUri.host.toLowerCase() &&
          remoteRes.statusCode >= 200 &&
          remoteRes.statusCode < 400) {
        LocalMediaProxyRouter.instance.rememberHostRoute(effectiveHost, useProxy: outcome.usedProxy);
      }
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
        final rawChunks = <int>[];
        await for (final chunk in remoteRes) {
          rawChunks.addAll(chunk);
        }
        final tsBytes = HikerWebProxyService.stripFakeImageHeaderToTs(
          Uint8List.fromList(rawChunks),
        );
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
        // M3U8 播放列表深度解析、自动中插广告清洗与重写（使用 3xx 重定向后的最终 URI 作为基准）
        final rawBody = await remoteRes.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
        final cleanAds = request.uri.queryParameters['clean_ads'] != '0';
        final rewrittenM3u8 = _rewriteM3u8(
          m3u8Content: rawBody,
          baseUrl: effectiveBaseUrl,
          proxyHost: request.headers.host ?? '127.0.0.1:$_port',
          headersJson: rawHeaders,
          cleanAds: cleanAds,
        );

        final rewrittenBytes = utf8.encode(rewrittenM3u8);
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl; charset=utf-8');
        request.response.headers.set(HttpHeaders.contentLengthHeader, rewrittenBytes.length.toString());
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'none');
        request.response.headers.set('Access-Control-Allow-Origin', '*');
        request.response.headers.set('Access-Control-Allow-Headers', '*');
        request.response.add(rewrittenBytes);
        await request.response.close();
      } else {
        // 普通媒体流 (TS / MP4 / 音频) 低延迟透明管道转发
        request.response.bufferOutput = false;
        request.response.statusCode = remoteRes.statusCode;

        remoteRes.headers.forEach((name, values) {
          final lowerName = name.toLowerCase();
          // 跳过传输控制相关头部
          if (lowerName != 'transfer-encoding' && lowerName != 'content-encoding') {
            for (final v in values) {
              request.response.headers.add(name, v);
            }
          }
        });
        request.response.headers.set('Access-Control-Allow-Origin', '*');
        request.response.headers.set('Access-Control-Allow-Headers', '*');

        final pipeDone = Completer<void>();
        late final StreamSubscription<List<int>> sub;
        void abortPipe() {
          if (!pipeDone.isCompleted) pipeDone.complete();
          unawaited(sub.cancel().catchError((_) {}));
        }
        sub = remoteRes.listen(
          (chunk) {
            if (!pipeDone.isCompleted) request.response.add(chunk);
          },
          onError: (_) => abortPipe(),
          onDone: () { if (!pipeDone.isCompleted) pipeDone.complete(); },
          cancelOnError: true,
        );
        unawaited(request.response.done.then((_) => abortPipe(), onError: (_) => abortPipe()));
        await pipeDone.future;
        try { await request.response.close(); } catch (_) {}
      }
    } catch (e) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write('Proxy error: $e');
        await request.response.close();
      } catch (_) {}
    }
  }

  /// 动态重写 M3U8 内容中的所有分片与密钥 URI（默认执行中插广告清洗与断层修复）
  String _rewriteM3u8({
    required String m3u8Content,
    required String baseUrl,
    required String proxyHost,
    String? headersJson,
    bool cleanAds = true,
  }) {
    final cleanedContent = (cleanAds && m3u8Content.contains('#EXTM3U') && !m3u8Content.contains('#EXT-X-STREAM-INF'))
        ? M3u8CleanerService.instance.fixM3u8(baseUrl, m3u8Content)
        : m3u8Content;
    final baseUri = Uri.parse(baseUrl);
    final lines = cleanedContent.split('\n');
    final sb = StringBuffer();

    for (int i = 0; i < lines.length; i++) {
      String line = lines[i].trim();
      if (line.isEmpty) {
        sb.write('\n');
        continue;
      }

      if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP')) {
        // 重写加密密钥 URI: #EXT-X-KEY:METHOD=AES-128,URI="key.php"
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) {
          final rawKeyUri = uriMatch.group(1)!;
          final resolvedKeyUri = baseUri.resolve(rawKeyUri).toString();
          final proxyKeyUri = _buildSegmentProxyUrl(proxyHost, resolvedKeyUri, headersJson);
          line = line.replaceFirst('URI="$rawKeyUri"', 'URI="$proxyKeyUri"');
        }
        sb.writeln(line);
      } else if (!line.startsWith('#')) {
        // 切片数据行 (TS / M4S / 绝对/相对 URL)
        final resolvedTsUri = baseUri.resolve(line).toString();
        final proxyTsUri = _buildSegmentProxyUrl(proxyHost, resolvedTsUri, headersJson);
        sb.writeln(proxyTsUri);
      } else {
        sb.writeln(line);
      }
    }

    return sb.toString();
  }

  /// 构建分片本地代理 URL
  String _buildSegmentProxyUrl(String proxyHost, String segmentUrl, String? headersJson) {
    final params = <String, String>{
      'url': segmentUrl,
    };
    if (headersJson != null && headersJson.isNotEmpty) {
      params['headers'] = headersJson;
    }
    return Uri(
      scheme: 'http',
      host: proxyHost.contains(':') ? proxyHost.split(':')[0] : proxyHost,
      port: proxyHost.contains(':') ? int.tryParse(proxyHost.split(':')[1]) ?? _port : _port,
      path: '/proxy',
      queryParameters: params,
    ).toString();
  }
}
