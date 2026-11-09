import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../database/app_database.dart';
import 'sync_models.dart';

/// 局域网高速 P2P 直连互通同步服务 (无需云端 / 解决 TV 遥控器输密码痛点)
class LanSyncService {
  static final LanSyncService instance = LanSyncService._init();
  HttpServer? _server;
  int port = 19890;
  bool _isRunning = false;

  LanSyncService._init();

  bool get isRunning => _isRunning;

  /// 获取本机在局域网中的全部 IPv4 地址
  Future<List<String>> getLocalIpAddresses() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          if (!addr.isLoopback) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return ips;
  }

  /// 启动本地极速同步接收服务端 (TV 或手机端接收)
  Future<String?> startServer({Function(SyncResult result)? onSyncReceived}) async {
    if (_isRunning) await stopServer();

    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      _isRunning = true;

      _server!.listen((HttpRequest request) async {
        // 设置跨域 CORS 头，方便 PC 网页端直接调用
        request.response.headers.add('Access-Control-Allow-Origin', '*');
        request.response.headers.add('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
        request.response.headers.add('Access-Control-Allow-Headers', 'Content-Type');

        if (request.method == 'OPTIONS') {
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
          return;
        }

        final path = request.uri.path;

        // 1. 获取本端数据快照 (GET /api/sync/export)
        if (request.method == 'GET' && path == '/api/sync/export') {
          final snapshot = await AppDatabase.instance.exportSnapshot();
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(snapshot));
          await request.response.close();
          return;
        }

        // 2. 接收对端数据快照并合流 (POST /api/sync/import)
        if (request.method == 'POST' && path == '/api/sync/import') {
          try {
            final body = await utf8.decoder.bind(request).join();
            final dynamic decoded = jsonDecode(body);
            if (decoded is Map<String, dynamic>) {
              await AppDatabase.instance.importSnapshot(decoded);

              final result = SyncResult(
                success: true,
                message: '已通过局域网秒级接收同步数据',
                ruleCount: (decoded['rules'] as List?)?.length ?? 0,
                historyCount: (decoded['history'] as List?)?.length ?? 0,
                favoriteCount: (decoded['favorites'] as List?)?.length ?? 0,
              );

              if (onSyncReceived != null) {
                onSyncReceived(result);
              }

              request.response.headers.contentType = ContentType.json;
              request.response.write(jsonEncode({'code': 200, 'message': 'success'}));
              await request.response.close();
              return;
            }
          } catch (e) {
            request.response.statusCode = HttpStatus.internalServerError;
            request.response.write(jsonEncode({'code': 500, 'error': e.toString()}));
            await request.response.close();
            return;
          }
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final ips = await getLocalIpAddresses();
      return ips.isNotEmpty ? 'http://${ips.first}:$port' : 'http://127.0.0.1:$port';
    } catch (_) {
      _isRunning = false;
      return null;
    }
  }

  /// 停止本地服务
  Future<void> stopServer() async {
    if (_server != null) {
      await _server!.close(force: true);
      _server = null;
    }
    _isRunning = false;
  }

  /// 主动向局域网对端 (如 TV 盒子) 发送当前本端数据快照
  Future<SyncResult> sendToTarget(String targetHostWithPort) async {
    try {
      var url = targetHostWithPort.trim();
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        url = 'http://$url';
      }
      if (!url.endsWith('/api/sync/import')) {
        if (url.endsWith('/')) {
          url = '${url}api/sync/import';
        } else {
          url = '$url/api/sync/import';
        }
      }

      final snapshot = await AppDatabase.instance.exportSnapshot();
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 5);

      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(snapshot));

      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        return SyncResult(
          success: true,
          message: '已成功推送至目标设备',
          ruleCount: (snapshot['rules'] as List?)?.length ?? 0,
          historyCount: (snapshot['history'] as List?)?.length ?? 0,
          favoriteCount: (snapshot['favorites'] as List?)?.length ?? 0,
        );
      } else {
        return SyncResult(
          success: false,
          message: '目标设备拒绝接收，状态码: ${res.statusCode}',
        );
      }
    } catch (e) {
      return SyncResult(
        success: false,
        message: '局域网推送失败: $e',
      );
    }
  }
}
