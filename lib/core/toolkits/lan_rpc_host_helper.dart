import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../sync/lan_sync_service.dart';
import 'neutral_lan_rpc_bridge.dart';

typedef LanPairingPromptCallback = Future<bool> Function(String clientName, String clientIp);

/// Android 前台保活通道、子网探测与配对确认辅助
class LanRpcHostHelper {
  LanRpcHostHelper._();

  static const MethodChannel _lanServiceChannel = MethodChannel('deepcloud/lan_service');
  static LanPairingPromptCallback? pairingPromptHandler;
  static Future<({bool approved, String token, String error})>? _pendingPairFuture;

  static Future<bool> startAndroidKeepalive(
    int port, {
    String owner = 'lan_rpc',
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final res = await _lanServiceChannel.invokeMethod<bool>(
        'startKeepalive',
        {'port': port, 'owner': owner},
      );
      return res ?? true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopAndroidKeepalive({String owner = 'lan_rpc'}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _lanServiceChannel.invokeMethod<bool>(
        'stopKeepalive',
        {'owner': owner},
      );
    } catch (_) {}
  }

  static Future<bool> isAndroidKeepaliveRunning() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _lanServiceChannel.invokeMethod<bool>('isKeepaliveRunning')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return (await _lanServiceChannel.invokeMethod<bool>('isIgnoringBatteryOptimizations')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openBatteryOptimizationSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await _lanServiceChannel.invokeMethod<bool>('openBatteryOptimizationSettings')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isAndroidForeground() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return (await _lanServiceChannel.invokeMethod<bool>('isForeground')) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> notifyPairingRequest(String clientName) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _lanServiceChannel.invokeMethod<bool>('notifyPairingRequest', {'clientName': clientName});
    } catch (_) {}
  }

  /// 手机端处理来自局域网桌面/TV 的 `/dsl/pair/request` 配对申请
  static Future<({bool approved, String token, String error})> handleIncomingPairRequest({
    required String clientName,
    required String clientIp,
  }) async {
    final inflight = _pendingPairFuture;
    if (inflight != null) return inflight;

    final future = () async {
      final handler = pairingPromptHandler;
      if (handler == null) {
        await notifyPairingRequest(clientName);
        return (approved: false, token: '', error: '请在手机端打开「墨海」界面后重试配对确认');
      }
      final fg = await isAndroidForeground();
      if (!fg) {
        await notifyPairingRequest(clientName);
        return (approved: false, token: '', error: '墨海当前处于后台，请在手机点开通知进入界面后重新点击配对');
      }
      bool ok = false;
      try {
        ok = await handler(clientName, clientIp).timeout(const Duration(seconds: 45), onTimeout: () => false);
      } catch (_) {
        ok = false;
      }
      if (!ok) {
        return (approved: false, token: '', error: '手机端拒绝或超时未确认配对');
      }
      final token = await NeutralLanRpcBridge.ensureServerToken();
      NeutralLanRpcBridge.updateLiveToken(token);
      return (approved: true, token: token, error: '');
    }();

    _pendingPairFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_pendingPairFuture, future)) _pendingPairFuture = null;
    }
  }

  /// 接收端（Windows/macOS/Linux）向 Android 端发起配对确认请求，手机确认后自动保存 `endpoint` 与 `token`
  static Future<Map<String, dynamic>> requestPairPeer(
    Dio dio, {
    required String endpoint,
    String title = '',
  }) async {
    final cleanEp = endpoint.trim().replaceAll(RegExp(r'/*$'), '');
    if (cleanEp.isEmpty) {
      return const {'ok': false, 'saved': false, 'error': '未选择有效的局域网协同设备'};
    }
    try {
      final resp = await dio.post<dynamic>(
        '$cleanEp/dsl/pair/request',
        data: {
          'clientName': LanSyncService.instance.localDeviceName,
          'clientId': LanSyncService.instance.deviceId,
        },
        options: Options(
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 50),
          validateStatus: (_) => true,
        ),
      );
      final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      if (data is Map && data['approved'] == true) {
        final token = '${data['token'] ?? ''}'.trim();
        await NeutralLanRpcBridge.saveConfig(endpoint: cleanEp, token: token);
        final name = '${data['deviceName'] ?? ''}'.trim();
        return {
          'ok': true,
          'saved': true,
          'approved': true,
          'endpoint': cleanEp,
          'deviceName': name.isNotEmpty ? name : title,
          'message': '手机端已确认配对',
        };
      }
      final err = (data is Map ? '${data['error'] ?? ''}' : '').trim();
      return {
        'ok': false,
        'saved': false,
        'approved': false,
        'error': err.isNotEmpty ? err : '手机端未同意此次配对请求（HTTP ${resp.statusCode}）',
      };
    } catch (e) {
      return {'ok': false, 'saved': false, 'approved': false, 'error': '无法连接手机协同节点: $e'};
    }
  }

  /// UDP 广播受阻时，并发探测本机私网 /24 子网的默认 RPC 端口 (19898)
  static Future<List<LanPeerDevice>> probeSubnetRpcPeers({int rpcPort = 19898}) async {
    final ips = await LanSyncService.instance.getLocalIpAddresses();
    final selfSet = ips.toSet();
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
    final candidates = <String>[
      for (final prefix in ordered.take(3))
        for (var i = 1; i <= 254; i++)
          if (!selfSet.contains('$prefix.$i')) '$prefix.$i',
    ];
    if (candidates.isEmpty) return const [];
    final found = <LanPeerDevice>[];
    final probeDio = Dio(BaseOptions(
      connectTimeout: const Duration(milliseconds: 350),
      receiveTimeout: const Duration(milliseconds: 450),
    ));
    await Future.wait(candidates.map((ip) async {
      try {
        final resp = await probeDio.get<dynamic>('http://$ip:$rpcPort/ping');
        final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
        if (data is Map && data['ok'] == true) {
          final plat = '${data['platform'] ?? 'unknown'}';
          final name = '${data['deviceName'] ?? ip}';
          final port = (data['port'] as num?)?.toInt() ?? rpcPort;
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
