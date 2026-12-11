import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../sync/lan_sync_service.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'toolkit_models.dart';

/// 桌面端 TVBox JAR 局域网协同优先路由与结构化引导辅助类
class LanTvboxRelayHelper {
  LanTvboxRelayHelper._();

  static bool get isDesktopNonAndroid =>
      !kIsWeb && !Platform.isAndroid && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// 桌面端处理 `tvbox_jar` 前优先检查并转发至已配对的局域网 Android 协同节点
  static Future<({bool handled, dynamic data, bool hasPeer, String? error})> tryRelayOnDesktop(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    if (!isDesktopNonAndroid || entry.kind != 'tvbox_jar') {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    final cfg = await NeutralLanRpcBridge.loadConfig();
    if (cfg.endpoint.isEmpty) {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    final remoteOut = await NeutralLanRpcBridge.invokePeer(
      dio,
      payload: {
        'appId': 'toolkit-tvbox-live-hub',
        'pipeline': 'resolveCatalogStage',
        'params': {'entry': entry.toJson(), 'stage': stage, 'step': step},
      },
      cancelToken: cancelToken,
    );
    if (remoteOut != null) {
      return (handled: true, data: remoteOut, hasPeer: true, error: null);
    }
    return (handled: false, data: null, hasPeer: true, error: NeutralLanRpcBridge.lastInvokeError);
  }

  /// 判断局部返回值是否为无有效数据的空数组或不支持/异常结果
  static bool isEmptyOrUnsupported(dynamic out) {
    if (out == null) return true;
    if (out is List) return out.isEmpty;
    if (out is Map) {
      if (out['supported'] == false || out['ok'] == false) return true;
      if (out.isEmpty) return true;
    }
    return false;
  }

  /// 生成桌面端未配对/本地 `.so` 不兼容时的结构化引导提示（避免静默返回空列表）
  static dynamic buildDesktopGuidance({
    required String stage,
    required String itemId,
    required String title,
    required bool hasConfiguredPeer,
    String? remoteError,
  }) {
    final errHint = (remoteError ?? '').trim();
    final msg = hasConfiguredPeer
        ? (errHint.isNotEmpty ? '局域网协同返回异常: $errHint' : '局域网 Android 协同节点暂不可达，请确认手机端已开启协同服务')
        : '此 Android JAR 源需局域网手机/盒子协同（或改用 JS / Python 源）';
    final sub = hasConfiguredPeer
        ? '请前往「同步 → 局域网互传与协同」重新扫描或检查节点在线状态'
        : '在同局域网 Android 设备开启「TVBox 算力节点」，并在电脑端一键配对即可使用';

    if (stage == 'categories') {
      return [
        {'label': hasConfiguredPeer ? '协同节点暂不可达' : '需连接局域网手机节点', 'value': '__lan_guide__'},
      ];
    }
    if (stage == 'detail') {
      return {
        'id': itemId,
        'title': title.isNotEmpty ? title : '需要局域网协同节点',
        'description': '$msg\n$sub',
        'playlists': const <Map<String, dynamic>>[],
      };
    }
    if (stage == 'play') {
      return {'url': '', 'error': msg};
    }
    return [
      {
        'id': '__lan_guide__',
        'title': msg,
        'subtitle': sub,
        'badge': hasConfiguredPeer ? '节点离线' : '需局域网协同',
      },
    ];
  }

  /// 一键将局域网发现的 Android 设备绑定为本地 `lanRpc` 协同节点
  static Future<String?> pairPeer(LanPeerDevice peer, {String token = ''}) async {
    final endpoint = peer.lanRpcEndpoint;
    if (endpoint == null || endpoint.isEmpty) return null;
    await NeutralLanRpcBridge.saveConfig(endpoint: endpoint, token: token.trim());
    return endpoint;
  }
}
