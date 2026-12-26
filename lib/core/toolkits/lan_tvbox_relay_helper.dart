import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../sync/lan_sync_service.dart';
import 'ios_jar_runtime_bridge.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'pc_jar_runtime_bridge.dart';
import 'toolkit_models.dart';

/// 桌面端与 iOS 端 TVBox/CatVod 局域网协同路由与结构化引导辅助类
class LanTvboxRelayHelper {
  LanTvboxRelayHelper._();

  static final Map<String, DateTime> _peerCooldownUntil = {};
  static const Duration _peerCooldownDuration = Duration(seconds: 45);

  @visibleForTesting
  static void clearPeerCooldown() => _peerCooldownUntil.clear();

  static bool get isDesktopNonAndroid =>
      !kIsWeb && !Platform.isAndroid && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isIosOrRestricted => !kIsWeb && Platform.isIOS;

  static bool shouldRelayOnRestricted({
    required String kind,
    bool? isIosOverride,
  }) {
    final ios = isIosOverride ?? isIosOrRestricted;
    if (!ios) return false;
    return kind == 'tvbox_jar' || kind == 'tvbox_cat' || kind == 'tvbox_py';
  }

  /// 向已配对局域网算力节点转发规则执行（支持 `tvbox_jar` / `tvbox_cat` / `tvbox_py`）
  static Future<({bool handled, dynamic data, bool hasPeer, String? error})> tryRelayOnDesktop(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
    bool forceRelay = false,
  }) async {
    final allowedKind = entry.kind == 'tvbox_jar' || entry.kind == 'tvbox_cat' || entry.kind == 'tvbox_py';
    if (!forceRelay && !isDesktopNonAndroid && !isIosOrRestricted) {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    if (!allowedKind) {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    if (!forceRelay && isDesktopNonAndroid && entry.kind == 'tvbox_jar') {
      final support = await PcJarRuntimeBridge.checkSupport();
      if (support['supported'] == true) {
        return (handled: false, data: null, hasPeer: false, error: null);
      }
    }
    if (!forceRelay && isIosOrRestricted && entry.kind == 'tvbox_jar' && IosJarRuntimeBridge.isSupported) {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    if (!forceRelay && isIosOrRestricted && entry.kind == 'tvbox_py') {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    final cfg = await NeutralLanRpcBridge.loadConfig();
    if (cfg.endpoint.isEmpty) {
      return (handled: false, data: null, hasPeer: false, error: null);
    }
    final coolUntil = _peerCooldownUntil[cfg.endpoint];
    if (coolUntil != null && DateTime.now().isBefore(coolUntil)) {
      return (handled: false, data: null, hasPeer: true, error: '协同节点离线冷却中');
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
      _peerCooldownUntil.remove(cfg.endpoint);
      return (handled: true, data: remoteOut, hasPeer: true, error: null);
    }
    _peerCooldownUntil[cfg.endpoint] = DateTime.now().add(_peerCooldownDuration);
    return (handled: false, data: null, hasPeer: true, error: NeutralLanRpcBridge.lastInvokeError);
  }

  static String? extractLocalDiagnostic(dynamic out) {
    if (out is Map) {
      final err = '${out['error'] ?? out['reason'] ?? out['message'] ?? ''}'.trim();
      return err.isEmpty ? null : err;
    }
    if (out is List && out.length == 1 && out.first is Map) {
      final m = out.first as Map;
      if (m['id'] == 'err_diag' || m['badge'] == '诊断') {
        return '${m['title'] ?? ''}'.replaceFirst(RegExp(r'^运行诊断[：:]?\s*'), '').trim();
      }
      if ('${m['value'] ?? ''}'.isEmpty && m['label'] != null && '${m['label']}' != '推荐') {
        return '${m['label']}'.trim();
      }
    }
    return null;
  }

  /// 判断局部返回值是否为无有效数据的空数组或不支持/异常结果
  static bool isEmptyOrUnsupported(dynamic out) {
    if (out == null) return true;
    if (out is List) {
      if (out.isEmpty) return true;
      if (out.every((e) => e is Map && (e['id'] == 'err_diag' || e['badge'] == '诊断' || '${e['title'] ?? ''}'.startsWith('运行诊断')))) {
        return true;
      }
      if (out.length == 1 && out.first is Map) {
        final first = out.first as Map;
        if (first['value'] == '' && first['label'] != null && '${first['label']}' != '推荐') return true;
      }
      return false;
    }
    if (out is Map) {
      if (out['supported'] == false || out['ok'] == false || out['requiresAndroidNative'] == true) return true;
      if (out.isEmpty) return true;
    }
    return false;
  }

  static bool isLocalAssetError(String? message) {
    final m = (message ?? '').trim();
    if (m.isEmpty) return false;
    return m.contains('未找到本地 Spider Jar 文件') ||
        m.contains('Spider jar MD5 校验失败') ||
        m.contains('未找到本地 Python 脚本') ||
        m.contains('未找到 Python 脚本文件');
  }

  /// 生成桌面/iOS 端未配对或本地受限时的结构化引导提示（避免静默返回空列表）
  static dynamic buildDesktopGuidance({
    required String stage,
    required String itemId,
    required String title,
    required bool hasConfiguredPeer,
    String? remoteError,
    String? localError,
    bool isIos = false,
  }) {
    final errHint = (remoteError ?? '').trim();
    final localHint = (localError ?? '').trim();
    final localAssetIssue = !hasConfiguredPeer && isLocalAssetError(localHint);
    final msg = hasConfiguredPeer
        ? (errHint.isNotEmpty ? '局域网协同返回异常: $errHint' : '局域网协同节点暂不可达，请确认手机/电脑端已开启协同服务')
        : (localAssetIssue
            ? localHint
            : (isIos
                ? (localHint.isNotEmpty
                    ? '$localHint（请配对局域网协同节点）'
                    : 'iOS 沙箱禁止运行未签名二进制（JAR/Node/部分原生 Python），请配对局域网节点协同执行')
                : (localHint.isNotEmpty ? localHint : '此 JAR 源需要受管外置 JRE 环境或局域网 Android 协同节点')));
    final sub = hasConfiguredPeer
        ? '请前往「同步 → 局域网互传与协同」重新扫描或检查节点在线状态'
        : (localAssetIssue
            ? '请将订阅压缩包中的 jar/ 或脚本文件一并解压到订阅同级目录，或直接整包导入 ZIP'
            : '在同局域网 Android 或桌面端开启「算力协同节点」，并在「同步 → 局域网协同」一键配对');

    if (stage == 'categories') {
      return [
        {
          'label': localAssetIssue
              ? '缺少本地文件'
              : (hasConfiguredPeer ? '协同节点暂不可达' : '需连接局域网手机节点'),
          'value': localAssetIssue ? '__local_asset_err__' : '__lan_guide__',
        },
      ];
    }
    if (stage == 'detail') {
      return {
        'id': itemId,
        'title': title.isNotEmpty ? title : (localAssetIssue ? '缺少本地文件' : '需要局域网协同节点'),
        'description': '$msg\n$sub',
        'playlists': const <Map<String, dynamic>>[],
      };
    }
    if (stage == 'play') {
      return {'url': '', 'error': msg};
    }
    return [
      {
        'id': localAssetIssue ? '__local_asset_err__' : '__lan_guide__',
        'title': msg,
        'subtitle': sub,
        'badge': localAssetIssue ? '缺少文件' : (hasConfiguredPeer ? '节点离线' : '需局域网协同'),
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
