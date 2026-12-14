import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../sync/lan_sync_service.dart';
import 'lan_rpc_host_helper.dart';
import 'pc_jar_runtime_bridge.dart';

/// 纯中立跨设备局域网 RPC 协同原语（`target: "lanRpc"`）
/// 仅负责按 Token 鉴权透传/执行已安装的 DSL 管线或沙箱调用，零内置业务协议。
class NeutralLanRpcBridge {
  NeutralLanRpcBridge._();

  static const int defaultRpcPort = 19898;
  static const String _prefEndpointKey = 'sys_lan_rpc_endpoint';
  static const String _prefTokenKey = 'sys_lan_rpc_token';
  static HttpServer? _server;
  static String _serverToken = '';
  static final Map<String, ({String targetUrl, DateTime expiresAt})> _streamTokens = {};
  static final ValueNotifier<bool> serverRunningNotifier = ValueNotifier<bool>(false);

  static bool isLoopbackOrLocalProxyUrl(String url) {
    final raw = url.trim();
    if (raw.startsWith('proxy://')) return true;
    final uri = Uri.tryParse(raw);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return false;
    final h = uri.host.toLowerCase();
    return h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '0.0.0.0';
  }

  static String? _normalizeLoopbackTarget(String raw, int localProxyPort) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('proxy://')) {
      if (localProxyPort <= 0) return null;
      final q = trimmed.substring(8).replaceFirst(RegExp(r'^\?'), '');
      return 'http://127.0.0.1:$localProxyPort/proxy${q.isEmpty ? '' : '?$q'}';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
    final h = uri.host.toLowerCase();
    if (h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '0.0.0.0') {
      final host = (h == '0.0.0.0') ? '127.0.0.1' : h;
      return uri.replace(host: host).toString();
    }
    return null;
  }

  static String registerStreamTarget(String loopbackUrl, {Duration ttl = const Duration(hours: 2)}) {
    final now = DateTime.now();
    _streamTokens.removeWhere((_, v) => v.expiresAt.isBefore(now));
    final rng = Random.secure();
    final tok = List.generate(12, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    _streamTokens[tok] = (targetUrl: loopbackUrl, expiresAt: now.add(ttl));
    return tok;
  }

  static String? resolveStreamTarget(String token) {
    final entry = _streamTokens[token.trim()];
    if (entry == null) return null;
    if (entry.expiresAt.isBefore(DateTime.now())) {
      _streamTokens.remove(token.trim());
      return null;
    }
    return entry.targetUrl;
  }

  /// 将协同节点返回的本机回环/本地代理地址重写为局域网可访问的短效 `/dsl/stream` 中继地址（不暴露鉴权 Token）
  static dynamic rewritePlayPayloadForPeer(dynamic out, String serverBaseUrl, {int localProxyPort = 0}) {
    final base = serverBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty || out == null) return out;
    if (out is String) {
      final target = _normalizeLoopbackTarget(out, localProxyPort);
      if (target == null) return out;
      final st = registerStreamTarget(target);
      return '$base/dsl/stream?st=$st';
    }
    if (out is List) {
      return out.map((item) => rewritePlayPayloadForPeer(item, base, localProxyPort: localProxyPort)).toList();
    }
    if (out is Map) {
      final copy = Map<String, dynamic>.from(out);
      for (final key in ['url', 'playUrl', 'play_url', 'src', 'urls', 'subtitles', 'subs', 'items']) {
        if (copy.containsKey(key) && copy[key] != null) {
          copy[key] = rewritePlayPayloadForPeer(copy[key], base, localProxyPort: localProxyPort);
        }
      }
      return copy;
    }
    return out;
  }

  static Future<void> _handleStreamProxy(HttpRequest req) async {
    final st = req.uri.queryParameters['st'] ?? '';
    final target = resolveStreamTarget(st);
    final uri = target != null ? Uri.tryParse(target) : null;
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || !isLoopbackOrLocalProxyUrl(uri.toString())) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final upReq = await client.getUrl(uri);
      for (final h in ['range', 'accept', 'user-agent']) {
        final v = req.headers.value(h);
        if (v != null && v.isNotEmpty) upReq.headers.set(h, v);
      }
      final upResp = await upReq.close();
      req.response.statusCode = upResp.statusCode;
      for (final h in ['content-type', 'content-range', 'accept-ranges', 'content-length']) {
        final v = upResp.headers.value(h);
        if (v != null && v.isNotEmpty) req.response.headers.set(h, v);
      }
      await upResp.pipe(req.response);
    } finally {
      client.close(force: true);
    }
  }

  static Future<({String endpoint, String token})> loadConfig() async {
    final ep = (await AppDatabase.instance.getVar(_prefEndpointKey)) ?? '';
    final tk = (await AppDatabase.instance.getVar(_prefTokenKey)) ?? '';
    return (endpoint: ep.trim(), token: tk.trim());
  }

  static Future<void> saveConfig({required String endpoint, String token = ''}) async {
    await AppDatabase.instance.putVar(_prefEndpointKey, endpoint.trim());
    await AppDatabase.instance.putVar(_prefTokenKey, token.trim());
  }

  static Future<String> ensureServerToken() async {
    if (!AppDatabase.isInitialized) {
      if (_serverToken.isNotEmpty) return _serverToken;
      return (100000 + Random.secure().nextInt(900000)).toString();
    }
    final cur = await loadConfig();
    if (cur.token.isNotEmpty) return cur.token;
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    await saveConfig(endpoint: cur.endpoint, token: code);
    return code;
  }

  static Future<String> regenerateServerToken() async {
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    if (AppDatabase.isInitialized) {
      final cur = await loadConfig();
      await saveConfig(endpoint: cur.endpoint, token: code);
    }
    _serverToken = code;
    return code;
  }

  static void updateLiveToken(String token) {
    _serverToken = token.trim();
  }

  static bool get isServerRunning => _server != null;
  static int get serverPort => _server?.port ?? 0;
  static String get serverToken => _serverToken;

  static Future<dynamic> execute(Map<String, dynamic> step, Dio dio, {CancelToken? cancelToken}) async {
    final action = '${step['action'] ?? 'invoke'}'.trim();
    if (action == 'status') {
      final cfg = AppDatabase.isInitialized ? await loadConfig() : (endpoint: '', token: '');
      final peers = LanSyncService.instance.peers
          .where((p) => p.platform.toLowerCase() == 'android')
          .toList();
      final readyPeers = peers.where((p) => p.hasLanRpc).length;
      final isAndroid = !kIsWeb && Platform.isAndroid;
      final ips = await LanSyncService.instance.getLocalIpAddresses();
      final localIp = ips.isNotEmpty ? ips.first : '127.0.0.1';
      return {
        'running': isServerRunning,
        'isAndroid': isAndroid,
        'port': serverPort,
        'localIp': localIp,
        'configured': cfg.endpoint.isNotEmpty,
        'keepaliveActive': isAndroid && isServerRunning,
        'endpoint': cfg.endpoint,
        'endpointLabel': cfg.endpoint.isNotEmpty
            ? cfg.endpoint
            : (readyPeers > 0 ? '已发现 $readyPeers 台 Android 设备，点击下方列表配对' : '暂未配对（仅接收局域网 Android 协同）'),
        'pairedBadge': isAndroid
            ? (isServerRunning ? '后台保活中' : '未启动')
            : (cfg.endpoint.isNotEmpty ? '已配对' : (readyPeers > 0 ? '发现 $readyPeers 台' : '未配对')),
        'serverStatusTitle': isServerRunning ? 'Android 后台协同服务 · 运行中' : 'Android 后台协同服务 · 未开启',
        'serverSubtitle': isServerRunning
            ? 'http://$localIp:$serverPort · 切出墨海不杀后台仍可代跑'
            : '点击立即启动后台协同与保活服务',
        'tokenStatusLabel': _serverToken.isNotEmpty
            ? '已开启配对确认保护 · 新设备需手机同意后接入'
            : '待配对确认授权',
        'peerCount': readyPeers,
        'hasToken': cfg.token.isNotEmpty,
      };
    }
    if (action == 'discoverPeers') {
      List<LanPeerDevice> peers = LanSyncService.instance.peers;
      try {
        peers = await LanSyncService.instance.discoverPeers(wait: const Duration(milliseconds: 650));
      } catch (_) {}
      if (peers.where((p) => p.platform.toLowerCase() == 'android').isEmpty) {
        final tcpPeers = await LanRpcHostHelper.probeSubnetRpcPeers();
        if (tcpPeers.isNotEmpty) peers = tcpPeers;
      }
      final androidPeers = peers
          .where((p) => p.platform.toLowerCase() == 'android')
          .toList();
      return androidPeers
          .map((p) => {
                'id': p.deviceId,
                'title': p.deviceName,
                'subtitle': p.lanRpcEndpoint ?? '${p.ip}:${p.port}',
                'badge': p.hasLanRpc ? 'Android 就绪' : '未开协同',
                'trailing': p.hasLanRpc ? '请求配对' : '需开节点',
                'endpoint': p.lanRpcEndpoint ?? '',
                'platform': p.platform,
                'hasLanRpc': p.hasLanRpc,
              })
          .toList();
    }
    if (action == 'pairPeer') {
      return LanRpcHostHelper.requestPairPeer(
        dio,
        endpoint: '${step['endpoint'] ?? ''}',
        title: '${step['title'] ?? ''}',
      );
    }
    if (action == 'clearConfig') {
      await saveConfig(endpoint: '', token: '');
      return const {'saved': true, 'ok': true};
    }
    if (action == 'resetToken') {
      await regenerateServerToken();
      return const {'ok': true};
    }
    if (action == 'startServer') {
      final canServe = !kIsWeb && (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (!canServe) {
        return {'running': false, 'port': 0, 'isAndroid': false};
      }
      final port = int.tryParse('${step['port'] ?? defaultRpcPort}') ?? defaultRpcPort;
      final token = '${step['token'] ?? ''}'.trim();
      final actualPort = await startServer(port: port, token: token);
      return {'running': actualPort > 0, 'port': actualPort, 'isAndroid': Platform.isAndroid};
    }
    if (action == 'stopServer') {
      await stopServer();
      return const {'running': false, 'port': 0};
    }
    if (action == 'saveConfig') {
      await saveConfig(endpoint: '${step['endpoint'] ?? ''}', token: '${step['token'] ?? ''}');
      return const {'saved': true};
    }
    final res = await invokePeer(
      dio,
      payload: step['payload'] is Map ? Map<String, dynamic>.from(step['payload'] as Map) : step,
      endpointOverride: '${step['endpoint'] ?? ''}'.trim(),
      tokenOverride: '${step['token'] ?? ''}'.trim(),
      cancelToken: cancelToken,
    );
    return res ?? step['fallback'];
  }

  static String? lastInvokeError;
  static Future<bool> Function(String appId, String capability, String resource)? capabilityPromptHandler;

  static Future<dynamic> invokePeer(
    Dio dio, {
    required Map<String, dynamic> payload,
    String endpointOverride = '',
    String tokenOverride = '',
    CancelToken? cancelToken,
  }) async {
    lastInvokeError = null;
    if (Zone.current[#dcLanRpcHop] == true) return null;
    final cfg = await loadConfig();
    final endpoint = endpointOverride.isNotEmpty ? endpointOverride : cfg.endpoint;
    final token = tokenOverride.isNotEmpty ? tokenOverride : cfg.token;
    if (endpoint.isEmpty) return null;

    final uri = Uri.parse(endpoint.endsWith('/') ? '${endpoint}dsl/invoke' : '$endpoint/dsl/invoke');
    try {
      final resp = await dio.post<dynamic>(
        uri.toString(),
        data: payload,
        options: Options(
          headers: {if (token.isNotEmpty) 'x-lan-token': token},
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (_) => true,
        ),
        cancelToken: cancelToken,
      );
      final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      if ((resp.statusCode ?? 0) >= 400) {
        if (data is Map && data['error'] != null) lastInvokeError = '${data['error']}';
        return null;
      }
      if (data is Map && data['ok'] == true) return data['data'];
      if (data is Map && data['error'] != null) lastInvokeError = '${data['error']}';
    } catch (e) {
      lastInvokeError = '$e';
    }
    return null;
  }

  static Future<int> startServer({int port = defaultRpcPort, String token = ''}) async {
    if (kIsWeb) return 0;
    var effectiveToken = token.trim();
    if (effectiveToken.isEmpty && Platform.isAndroid && AppDatabase.isInitialized) {
      effectiveToken = await ensureServerToken();
    }
    if (_server != null && _serverToken == effectiveToken) {
      if (Platform.isAndroid) {
        unawaited(LanRpcHostHelper.startAndroidKeepalive(_server!.port));
      }
      return _server!.port;
    }
    await stopServer();
    _serverToken = effectiveToken;
    final srv = await Zone.root.run(() async {
      try {
        return await HttpServer.bind(InternetAddress.anyIPv4, port);
      } catch (_) {
        return await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
    });
    _server = srv;
    serverRunningNotifier.value = true;
    LanSyncService.instance.lanRpcPortProvider = () => srv.port;
    if (!LanSyncService.instance.isRunning) {
      unawaited(Zone.root.run(() => LanSyncService.instance.startServer()));
    }
    if (Platform.isAndroid) {
      unawaited(LanRpcHostHelper.startAndroidKeepalive(srv.port));
    }
    Zone.root.run(() => srv.listen((HttpRequest req) async {
      try {
        if (req.uri.path == '/ping') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'platform': Platform.operatingSystem,
            'deviceName': LanSyncService.instance.localDeviceName,
            'port': srv.port,
          }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/dsl/pair/request' && req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          final map = body.trim().isNotEmpty ? (jsonDecode(body) as Map<String, dynamic>? ?? const {}) : const {};
          final clientName = '${map['clientName'] ?? '局域网设备'}'.trim();
          final clientIp = req.connectionInfo?.remoteAddress.address ?? '';
          final decision = await LanRpcHostHelper.handleIncomingPairRequest(clientName: clientName, clientIp: clientIp);
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': decision.approved,
            'approved': decision.approved,
            if (decision.approved) 'token': decision.token,
            if (decision.approved) 'deviceName': LanSyncService.instance.localDeviceName,
            if (decision.approved) 'port': srv.port,
            if (!decision.approved) 'error': decision.error,
          }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/dsl/stream' && req.method == 'GET') {
          await _handleStreamProxy(req);
          return;
        }
        if (_serverToken.isNotEmpty && req.headers.value('x-lan-token') != _serverToken) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        if (req.uri.path == '/dsl/invoke' && req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          final payload = jsonDecode(body) as Map<String, dynamic>;
          final appId = '${payload['appId'] ?? ''}'.trim();
          final role = '${payload['role'] ?? 'catalog-provider'}'.trim();
          final pipeline = '${payload['pipeline'] ?? 'resolveCatalogStage'}'.trim();
          final params = Map<String, dynamic>.from(payload['params'] as Map? ?? payload);
          final exec = DslIsolateExecutor(
            appResolver: DslAppRepository.resolveAppById,
            capabilityPolicy: capabilityPromptHandler != null ? DslCapabilityPolicy(prompt: capabilityPromptHandler) : null,
          );
          final reqToken = CancelToken();

          final out = await Zone.root.run(() => runZoned(() async {
            if (appId.isNotEmpty) {
              final pkg = await DslAppRepository.resolveAppById(appId);
              if (pkg == null) throw StateError('未安装目标 DSL 工具包: $appId');
              return (await exec.execute(pkg, pipeline, {'params': params, 'state': const {}, 'route': const {}},
                      cancelToken: reqToken, bypassCache: true))
                  .data;
            }
            try {
              return await DslRoleDispatcher.executeCallRole(
                {'op': 'callRole', 'role': role, 'pipeline': pipeline, 'params': params, 'mode': 'first-success'},
                exec,
                appResolver: DslAppRepository.resolveAppById,
                cancelToken: reqToken,
                bypassCache: true,
              );
            } catch (roleErr) {
              if (role == 'catalog-provider' && '$roleErr'.contains('CALL_ROLE_NOT_FOUND')) {
                final fallbackPkg = await DslAppRepository.resolveAppById('toolkit-tvbox-live-hub');
                if (fallbackPkg != null && fallbackPkg.pipelines.containsKey(pipeline)) {
                  return (await exec.execute(fallbackPkg, pipeline, {'params': params, 'state': const {}, 'route': const {}},
                          cancelToken: reqToken, bypassCache: true))
                      .data;
                }
              }
              rethrow;
            }
          }, zoneValues: const {#dcLanRpcHop: true}));
          final hostHdr = (req.headers.value('host') ?? '').trim();
          final serverBase = hostHdr.isNotEmpty ? 'http://$hostHdr' : 'http://127.0.0.1:${srv.port}';
          final rewritten = ('${params['stage'] ?? ''}' == 'play')
              ? rewritePlayPayloadForPeer(out, serverBase, localProxyPort: PcJarRuntimeBridge.activeProxyPort)
              : out;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true, 'data': rewritten}));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      } catch (e) {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write(jsonEncode({'ok': false, 'error': '$e'}));
        await req.response.close();
      }
    }));
    return srv.port;
  }

  static Future<void> stopServer() async {
    final s = _server;
    _server = null;
    serverRunningNotifier.value = false;
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(LanRpcHostHelper.stopAndroidKeepalive());
    }
    if (s != null) await s.close(force: true);
  }
}
