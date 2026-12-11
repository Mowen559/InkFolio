import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../sync/lan_sync_service.dart';

/// 纯中立跨设备局域网 RPC 协同原语（`target: "lanRpc"`）
/// 仅负责按 Token 鉴权透传/执行已安装的 DSL 管线或沙箱调用，零内置业务协议。
class NeutralLanRpcBridge {
  NeutralLanRpcBridge._();

  static const int defaultRpcPort = 19898;
  static const String _prefEndpointKey = 'sys_lan_rpc_endpoint';
  static const String _prefTokenKey = 'sys_lan_rpc_token';
  static HttpServer? _server;
  static String _serverToken = '';
  static final ValueNotifier<bool> serverRunningNotifier = ValueNotifier<bool>(false);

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
    final cur = await loadConfig();
    if (cur.token.isNotEmpty) return cur.token;
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    await saveConfig(endpoint: cur.endpoint, token: code);
    return code;
  }

  static bool get isServerRunning => _server != null;
  static int get serverPort => _server?.port ?? 0;
  static String get serverToken => _serverToken;

  static Future<dynamic> execute(Map<String, dynamic> step, Dio dio, {CancelToken? cancelToken}) async {
    final action = '${step['action'] ?? 'invoke'}'.trim();
    if (action == 'status') {
      final cfg = await loadConfig();
      final peers = LanSyncService.instance.peers
          .where((p) => p.platform.toLowerCase() == 'android')
          .toList();
      final readyPeers = peers.where((p) => p.hasLanRpc).length;
      final isAndroid = !kIsWeb && Platform.isAndroid;
      return {
        'running': isServerRunning,
        'isAndroid': isAndroid,
        'port': serverPort,
        'endpoint': cfg.endpoint,
        'endpointLabel': cfg.endpoint.isNotEmpty
            ? cfg.endpoint
            : (readyPeers > 0 ? '已发现 $readyPeers 台 Android 设备，点击配对' : '暂未配对（仅接收局域网 Android 协同）'),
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
        final tcpPeers = await _probeSubnetRpcPeers(dio);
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
                'trailing': p.hasLanRpc ? '一键配对' : '需开节点',
                'endpoint': p.lanRpcEndpoint ?? '',
                'platform': p.platform,
                'hasLanRpc': p.hasLanRpc,
              })
          .toList();
    }
    if (action == 'startServer') {
      if (kIsWeb || !Platform.isAndroid) {
        return const {'running': false, 'port': 0, 'isAndroid': false};
      }
      final port = int.tryParse('${step['port'] ?? defaultRpcPort}') ?? defaultRpcPort;
      final token = '${step['token'] ?? ''}'.trim();
      final actualPort = await startServer(port: port, token: token);
      return {'running': actualPort > 0, 'port': actualPort, 'isAndroid': true};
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

  static Future<dynamic> invokePeer(
    Dio dio, {
    required Map<String, dynamic> payload,
    String endpointOverride = '',
    String tokenOverride = '',
    CancelToken? cancelToken,
  }) async {
    if (Zone.current[#dcLanRpcHop] == true) return null;
    final cfg = await loadConfig();
    final endpoint = endpointOverride.isNotEmpty ? endpointOverride : cfg.endpoint;
    final token = tokenOverride.isNotEmpty ? tokenOverride : cfg.token;
    if (endpoint.isEmpty) return null;

    final uri = Uri.parse(endpoint.endsWith('/') ? '${endpoint}dsl/invoke' : '$endpoint/dsl/invoke');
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
    if ((resp.statusCode ?? 0) >= 400) return null;
    final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    if (data is Map && data['ok'] == true) return data['data'];
    return null;
  }

  static Future<int> startServer({int port = defaultRpcPort, String token = ''}) async {
    if (kIsWeb) return 0;
    await stopServer();
    _serverToken = token.trim();
    HttpServer srv;
    try {
      srv = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } catch (_) {
      srv = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = srv;
    serverRunningNotifier.value = true;
    LanSyncService.instance.lanRpcPortProvider = () => srv.port;
    if (!LanSyncService.instance.isRunning) {
      unawaited(LanSyncService.instance.startServer());
    }
    srv.listen((HttpRequest req) async {
      try {
        if (_serverToken.isNotEmpty && req.headers.value('x-lan-token') != _serverToken) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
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
        if (req.uri.path == '/dsl/invoke' && req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          final payload = jsonDecode(body) as Map<String, dynamic>;
          final appId = '${payload['appId'] ?? ''}'.trim();
          final role = '${payload['role'] ?? 'catalog-provider'}'.trim();
          final pipeline = '${payload['pipeline'] ?? 'resolveCatalogStage'}'.trim();
          final params = Map<String, dynamic>.from(payload['params'] as Map? ?? payload);
          final exec = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);

          final out = await runZoned(() async {
            if (appId.isNotEmpty) {
              final pkg = await DslAppRepository.resolveAppById(appId);
              if (pkg == null) throw StateError('未安装目标 DSL 工具包: $appId');
              return (await exec.execute(pkg, pipeline, {'params': params, 'state': const {}, 'route': const {}}, bypassCache: true)).data;
            }
            return DslRoleDispatcher.executeCallRole(
              {'op': 'callRole', 'role': role, 'pipeline': pipeline, 'params': params, 'mode': 'first-success'},
              exec,
              appResolver: DslAppRepository.resolveAppById,
              bypassCache: true,
            );
          }, zoneValues: const {#dcLanRpcHop: true});
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true, 'data': out}));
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
    });
    return srv.port;
  }

  static Future<void> stopServer() async {
    final s = _server;
    _server = null;
    serverRunningNotifier.value = false;
    if (s != null) await s.close(force: true);
  }

  /// UDP 广播受阻时，并发探测本机私网 /24 子网的默认 RPC 端口 (19898)
  static Future<List<LanPeerDevice>> _probeSubnetRpcPeers(Dio dio) async {
    final ips = await LanSyncService.instance.getLocalIpAddresses();
    final selfSet = ips.toSet();
    final candidates = <String>[];
    final prefixes = <String>{};
    for (final ip in ips) {
      final parts = ip.split('.');
      if (parts.length != 4) continue;
      final p0 = int.tryParse(parts[0]) ?? 0;
      final p1 = int.tryParse(parts[1]) ?? 0;
      final isPrivate = p0 == 10 || (p0 == 192 && p1 == 168) || (p0 == 172 && p1 >= 16 && p1 <= 31);
      if (isPrivate) prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
    }
    final ordered = prefixes.toList()
      ..sort((a, b) {
        int rank(String p) => p.startsWith('192.168.') ? 0 : (p.startsWith('10.') ? 1 : 2);
        return rank(a).compareTo(rank(b));
      });
    for (final prefix in ordered.take(3)) {
      for (var i = 1; i <= 254; i++) {
        final target = '$prefix.$i';
        if (!selfSet.contains(target)) candidates.add(target);
      }
    }
    if (candidates.isEmpty) return const [];
    final found = <LanPeerDevice>[];
    final probeDio = Dio(BaseOptions(
      connectTimeout: const Duration(milliseconds: 350),
      receiveTimeout: const Duration(milliseconds: 450),
    ));
    await Future.wait(candidates.map((ip) async {
      try {
        final resp = await probeDio.get<dynamic>('http://$ip:$defaultRpcPort/ping');
        final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
        if (data is Map && data['ok'] == true) {
          final plat = '${data['platform'] ?? 'unknown'}';
          final name = '${data['deviceName'] ?? ip}';
          final port = (data['port'] as num?)?.toInt() ?? defaultRpcPort;
          found.add(LanPeerDevice(
            deviceId: 'tcp_$ip:$port',
            deviceName: name,
            platform: plat,
            ip: ip,
            port: port,
            lastSeenMs: DateTime.now().millisecondsSinceEpoch,
            lanRpcPort: port,
            capabilities: const ['tvbox_jar'],
          ));
        }
      } catch (_) {}
    }));
    probeDio.close(force: true);
    return found;
  }
}
