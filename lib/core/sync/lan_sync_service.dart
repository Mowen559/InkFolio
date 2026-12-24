import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_lan_preview_handler.dart';
import 'sync_models.dart';

/// 局域网在线节点描述
class LanPeerDevice {
  final String deviceId, deviceName, platform, ip;
  final int port, lastSeenMs;
  final int? lanRpcPort;
  final List<String> capabilities;

  const LanPeerDevice({
    required this.deviceId, required this.deviceName, required this.platform,
    required this.ip, required this.port, required this.lastSeenMs,
    this.lanRpcPort, this.capabilities = const [],
  });

  String get endpoint => '$ip:$port';
  bool get hasLanRpc => (lanRpcPort ?? 0) > 0;
  String? get lanRpcEndpoint => hasLanRpc ? 'http://$ip:$lanRpcPort' : null;
}

/// 跨端局域网视频播放接力载荷
class LanPlaybackHandoffPayload {
  final String title;
  final String seriesTitle;
  final String episodeTitle;
  final String videoUrl;
  final String sourceUrl;
  final String detailUrl;
  final String ruleTitle;
  final int positionSeconds;
  final int durationSeconds;
  final Map<String, String> headers;
  final List<Map<String, String>> episodes;
  final int episodeIndex;
  final String senderName;

  const LanPlaybackHandoffPayload({
    required this.title,
    this.seriesTitle = '',
    this.episodeTitle = '',
    required this.videoUrl,
    this.sourceUrl = '',
    this.detailUrl = '',
    this.ruleTitle = '',
    this.positionSeconds = 0,
    this.durationSeconds = 0,
    this.headers = const {},
    this.episodes = const [],
    this.episodeIndex = 0,
    this.senderName = '',
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        'videoUrl': videoUrl,
        'sourceUrl': sourceUrl,
        'detailUrl': detailUrl,
        'ruleTitle': ruleTitle,
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
        'headers': headers,
        'episodes': episodes,
        'episodeIndex': episodeIndex,
        'senderName': senderName,
      };

  factory LanPlaybackHandoffPayload.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k != null && v != null) headers[k.toString()] = v.toString();
      });
    }
    final rawEps = json['episodes'];
    final eps = <Map<String, String>>[];
    if (rawEps is List) {
      for (final item in rawEps) {
        if (item is Map) {
          final u = item['url']?.toString() ?? '';
          if (u.isNotEmpty) {
            eps.add({
              'title': item['title']?.toString() ?? '',
              'url': u,
            });
          }
        }
      }
    }
    return LanPlaybackHandoffPayload(
      title: json['title']?.toString() ?? '播放接力',
      seriesTitle: json['seriesTitle']?.toString() ?? '',
      episodeTitle: json['episodeTitle']?.toString() ?? '',
      videoUrl: json['videoUrl']?.toString() ?? '',
      sourceUrl: json['sourceUrl']?.toString() ?? '',
      detailUrl: json['detailUrl']?.toString() ?? '',
      ruleTitle: json['ruleTitle']?.toString() ?? '',
      positionSeconds: (json['positionSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      headers: headers,
      episodes: eps,
      episodeIndex: (json['episodeIndex'] as num?)?.toInt() ?? 0,
      senderName: json['senderName']?.toString() ?? '',
    );
  }
}

/// 局域网 P2P 自动发现、数据秒传与 PC ↔ 手机一键播放接力服务
class LanSyncService extends ChangeNotifier {
  static final LanSyncService instance = LanSyncService._init();
  static const String protocolMagic = 'DEEPCLOUD_LAN_V1';
  static const int defaultHttpPort = 19890;
  static const int discoveryUdpPort = 19891;

  HttpServer? _server;
  RawDatagramSocket? _udpSocket;
  int port = defaultHttpPort;
  bool _isRunning = false;
  final String _deviceId = 'dc_${Platform.operatingSystem}_${DateTime.now().millisecondsSinceEpoch % 100000}';
  final Map<String, LanPeerDevice> _peers = {};
  void Function(LanPlaybackHandoffPayload payload)? onHandoffReceived;
  int? Function()? lanRpcPortProvider;
  List<String> Function()? lanCapabilitiesProvider;
  /// 局域网整库导入/导出必须显式启用并携带匹配的配对令牌（默认禁用，防同 Wi-Fi 零鉴权拖库）
  String? syncAuthToken;
  bool _isSyncAuthorized(HttpRequest req) {
    final expected = (syncAuthToken ?? '').trim();
    if (expected.isEmpty) return false;
    final actual = (req.headers.value('x-deepcloud-sync-token') ?? '').trim();
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
    }
    return diff == 0;
  }

  Map<String, dynamic> _discoveryMeta() {
    final rpcPort = lanRpcPortProvider?.call();
    final caps = lanCapabilitiesProvider?.call() ?? (rpcPort != null && rpcPort > 0 ? const ['tvbox_jar'] : const <String>[]);
    return {if (rpcPort != null && rpcPort > 0) 'lanRpcPort': rpcPort, if (caps.isNotEmpty) 'capabilities': caps};
  }

  LanSyncService._init();

  bool get isRunning => _isRunning;
  String get deviceId => _deviceId;
  List<LanPeerDevice> get peers => _peers.values.toList()..sort((a, b) => b.lastSeenMs.compareTo(a.lastSeenMs));

  String get localDeviceName {
    final host = Platform.localHostname.trim();
    final osLabel = Platform.isAndroid
        ? 'Android'
        : (Platform.isIOS ? 'iOS' : (Platform.isWindows ? 'Windows' : Platform.operatingSystem));
    return host.isNotEmpty ? '$host ($osLabel)' : 'DeepCloud $osLabel';
  }

  Future<List<String>> getLocalIpAddresses() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) ips.add(addr.address);
        }
      }
    } catch (_) {}
    return ips;
  }

  Future<String?> startServer({
    int? preferredPort,
    Function(SyncResult result)? onSyncReceived,
    bool enableUdpDiscovery = true,
  }) async {
    if (_isRunning) await stopServer();
    final bindPort = preferredPort ?? defaultHttpPort;

    try {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, bindPort);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      port = _server!.port;
      _isRunning = true;

      _server!.listen((HttpRequest req) => _handleHttpRequest(req, onSyncReceived));
      if (enableUdpDiscovery) {
        await _bindUdpDiscovery();
      }
      notifyListeners();

      final ips = await getLocalIpAddresses();
      return ips.isNotEmpty ? 'http://${ips.first}:$port' : 'http://127.0.0.1:$port';
    } catch (_) {
      _isRunning = false;
      notifyListeners();
      return null;
    }
  }

  Future<void> _handleHttpRequest(
    HttpRequest request,
    Function(SyncResult result)? onSyncReceived,
  ) async {
    final path = request.uri.path;
    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
      return;
    }
    try {
      if (await DslLanPreviewHandler.tryHandle(request, localDeviceName)) return;
      if (request.method == 'GET' && path == '/api/lan/ping') {
        await _writeJson(request, {
          'code': 200, 'ok': true, 'deviceId': _deviceId, 'deviceName': localDeviceName,
          'platform': Platform.operatingSystem, 'port': port, ..._discoveryMeta(),
        });
        return;
      }

      if (path == '/api/sync/export' || path == '/api/sync/import') {
        if (!_isSyncAuthorized(request)) {
          request.response.statusCode = HttpStatus.forbidden;
          await _writeJson(request, {'code': 403, 'error': 'LAN sync requires explicit pairing token'});
          return;
        }
      }
      if (request.method == 'GET' && path == '/api/sync/export') {
        await _writeJson(request, await AppDatabase.instance.exportSnapshot());
        return;
      }
      if (request.method == 'POST' && path == '/api/sync/import') {
        final decoded = jsonDecode(await utf8.decoder.bind(request).join());
        if (decoded is Map<String, dynamic>) {
          await AppDatabase.instance.importSnapshot(decoded);
          onSyncReceived?.call(SyncResult(
            success: true, message: '已通过局域网秒级接收同步数据',
            ruleCount: (decoded['rules'] as List?)?.length ?? 0,
            historyCount: (decoded['history'] as List?)?.length ?? 0,
            favoriteCount: (decoded['favorites'] as List?)?.length ?? 0,
          ));
          await _writeJson(request, {'code': 200, 'message': 'success'});
          return;
        }
      }

      if (request.method == 'POST' && path == '/api/lan/handoff') {
        final body = await utf8.decoder.bind(request).join();
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          final payload = LanPlaybackHandoffPayload.fromJson(decoded);
          if (payload.videoUrl.isEmpty && payload.sourceUrl.isEmpty) {
            request.response.statusCode = HttpStatus.badRequest;
            await _writeJson(request, {'code': 400, 'error': 'missing videoUrl'});
            return;
          }
          onHandoffReceived?.call(payload);
          await _writeJson(request, {
            'code': 200,
            'ok': true,
            'receiverName': localDeviceName,
          });
          return;
        }
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      await _writeJson(request, {'code': 500, 'error': '$e'});
    }
  }

  Future<void> _writeJson(HttpRequest req, Object payload) async {
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(payload));
    await req.response.close();
  }

  Future<void> _bindUdpDiscovery() async {
    try {
      _udpSocket?.close();
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryUdpPort,
        reuseAddress: true,
      );
      _udpSocket!.broadcastEnabled = true;
      _udpSocket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = _udpSocket?.receive();
        if (dg == null) return;
        _handleUdpDatagram(dg);
      });
    } catch (_) {}
  }

  void _handleUdpDatagram(Datagram dg) {
    try {
      final map = jsonDecode(utf8.decode(dg.data, allowMalformed: true));
      if (map is! Map || map['magic'] != protocolMagic) return;
      final peerId = map['deviceId']?.toString() ?? '';
      if (peerId.isEmpty || peerId == _deviceId) return;

      final peerPort = (map['httpPort'] as num?)?.toInt() ?? defaultHttpPort;
      final capsRaw = map['capabilities'];
      final peer = LanPeerDevice(
        deviceId: peerId, deviceName: map['deviceName']?.toString() ?? dg.address.address,
        platform: map['platform']?.toString() ?? 'unknown', ip: dg.address.address,
        port: peerPort, lastSeenMs: DateTime.now().millisecondsSinceEpoch,
        lanRpcPort: (map['lanRpcPort'] as num?)?.toInt(),
        capabilities: capsRaw is List ? capsRaw.map((e) => '$e').toList() : const [],
      );
      _peers[peer.endpoint] = peer;
      notifyListeners();

      if (map['type'] == 'discover' && _isRunning) {
        final reply = utf8.encode(jsonEncode({
          'magic': protocolMagic, 'type': 'announce', 'deviceId': _deviceId,
          'deviceName': localDeviceName, 'platform': Platform.operatingSystem,
          'httpPort': port, ..._discoveryMeta(),
        }));
        _udpSocket?.send(reply, dg.address, dg.port);
      }
    } catch (_) {}
  }

  /// 广播探测同一 Wi-Fi 下的 PC (Electron) 与手机/TV (Flutter) 设备
  Future<List<LanPeerDevice>> discoverPeers({Duration wait = const Duration(milliseconds: 900)}) async {
    RawDatagramSocket? tempSocket;
    try {
      final sock = _udpSocket ??
          (tempSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)..broadcastEnabled = true);
      if (tempSocket != null) {
        tempSocket.listen((ev) {
          if (ev != RawSocketEvent.read) return;
          final dg = tempSocket?.receive();
          if (dg != null) _handleUdpDatagram(dg);
        });
      }
      final packet = utf8.encode(jsonEncode({
        'magic': protocolMagic, 'type': 'discover', 'deviceId': _deviceId,
        'deviceName': localDeviceName, 'platform': Platform.operatingSystem,
        'httpPort': port, ..._discoveryMeta(),
      }));
      sock.send(packet, InternetAddress('255.255.255.255'), discoveryUdpPort);
      final localIps = await getLocalIpAddresses();
      for (final ip in localIps) {
        final parts = ip.split('.');
        if (parts.length == 4) {
          sock.send(packet, InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'), discoveryUdpPort);
        }
      }
      await Future.delayed(wait);
    } catch (_) {
    } finally {
      tempSocket?.close();
    }
    notifyListeners();
    return peers;
  }

  Future<void> stopServer() async {
    _udpSocket?.close();
    _udpSocket = null;
    if (_server != null) {
      await _server!.close(force: true);
      _server = null;
    }
    _isRunning = false;
    notifyListeners();
  }

  static String _normalizeBaseUrl(String targetHostWithPort) {
    var raw = targetHostWithPort.trim();
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    final uri = Uri.parse(raw);
    final effectivePort = uri.hasPort ? uri.port : defaultHttpPort;
    return '${uri.scheme}://${uri.host}:$effectivePort';
  }

  Future<LanPeerDevice?> probeTarget(String targetHostWithPort) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final base = _normalizeBaseUrl(targetHostWithPort);
      final req = await client.getUrl(Uri.parse('$base/api/lan/ping'));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) return null;
      final body = jsonDecode(await utf8.decoder.bind(res).join()) as Map<String, dynamic>;
      final uri = Uri.parse(base);
      final capsRaw = body['capabilities'];
      final peer = LanPeerDevice(
        deviceId: body['deviceId']?.toString() ?? base,
        deviceName: body['deviceName']?.toString() ?? uri.host,
        platform: body['platform']?.toString() ?? 'remote',
        ip: uri.host, port: (body['port'] as num?)?.toInt() ?? uri.port,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
        lanRpcPort: (body['lanRpcPort'] as num?)?.toInt(),
        capabilities: capsRaw is List ? capsRaw.map((e) => '$e').toList() : const [],
      );
      _peers[peer.endpoint] = peer;
      notifyListeners();
      return peer;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<SyncResult> sendToTarget(String targetHostWithPort, {String? authToken}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final base = _normalizeBaseUrl(targetHostWithPort);
      final snapshot = await AppDatabase.instance.exportSnapshot();
      final req = await client.postUrl(Uri.parse('$base/api/sync/import'));
      req.headers.contentType = ContentType.json;
      final tok = (authToken ?? syncAuthToken ?? '').trim();
      if (tok.isNotEmpty) req.headers.set('X-DeepCloud-Sync-Token', tok);
      req.add(utf8.encode(jsonEncode(snapshot)));
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        return SyncResult(
          success: true,
          message: '已成功推送至目标设备 ($base)',
          ruleCount: (snapshot['rules'] as List?)?.length ?? 0,
          historyCount: (snapshot['history'] as List?)?.length ?? 0,
          favoriteCount: (snapshot['favorites'] as List?)?.length ?? 0,
        );
      }
      return SyncResult(success: false, message: '目标设备拒绝接收，状态码: ${res.statusCode}');
    } catch (e) {
      return SyncResult(success: false, message: '局域网推送失败: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// 一键将当前播放状态连同进度与选集投送至局域网 PC / 手机续播
  Future<(bool, String)> sendPlaybackHandoff(
    String targetHostWithPort,
    LanPlaybackHandoffPayload payload,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final base = _normalizeBaseUrl(targetHostWithPort);
      final enriched = LanPlaybackHandoffPayload(
        title: payload.title,
        seriesTitle: payload.seriesTitle,
        episodeTitle: payload.episodeTitle,
        videoUrl: payload.videoUrl,
        sourceUrl: payload.sourceUrl,
        detailUrl: payload.detailUrl,
        ruleTitle: payload.ruleTitle,
        positionSeconds: payload.positionSeconds,
        durationSeconds: payload.durationSeconds,
        headers: payload.headers,
        episodes: payload.episodes,
        episodeIndex: payload.episodeIndex,
        senderName: payload.senderName.isNotEmpty ? payload.senderName : localDeviceName,
      );
      final req = await client.postUrl(Uri.parse('$base/api/lan/handoff'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(enriched.toJson())));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode == HttpStatus.ok) {
        String receiver = base;
        try {
          final m = jsonDecode(body);
          if (m is Map && m['receiverName'] != null) receiver = m['receiverName'].toString();
        } catch (_) {}
        return (true, '已成功投送至「$receiver」接力续播');
      }
      return (false, '对端响应异常 (${res.statusCode})');
    } catch (e) {
      return (false, '连接目标设备失败，请确认对方已开启局域网接收: $e');
    } finally {
      client.close(force: true);
    }
  }
}
