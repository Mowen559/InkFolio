import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'sync_models.dart';

class WebDavNetworkStatus {
  final bool isConnected;
  final bool isWifiOrEthernet;
  final bool isMetered;

  const WebDavNetworkStatus({
    required this.isConnected,
    required this.isWifiOrEthernet,
    required this.isMetered,
  });

  static const WebDavNetworkStatus unmetered = WebDavNetworkStatus(
    isConnected: true,
    isWifiOrEthernet: true,
    isMetered: false,
  );
}

/// WebDAV 网络与流量守卫（判定 Wi-Fi / 计费蜂窝网络 / 环回测试通道）
class WebDavNetworkGuard {
  WebDavNetworkGuard._();

  static const MethodChannel _deviceChannel = MethodChannel('deepcloud/device');

  @visibleForTesting
  static Future<WebDavNetworkStatus> Function()? statusResolverOverride;

  static bool isLoopbackUrl(String rawUrl) {
    try {
      final host = Uri.parse(rawUrl.trim()).host.toLowerCase();
      return host == '127.0.0.1' || host == 'localhost' || host == '::1';
    } catch (_) {
      return false;
    }
  }

  static Future<WebDavNetworkStatus> queryStatus() async {
    if (statusResolverOverride != null) {
      return statusResolverOverride!();
    }
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return WebDavNetworkStatus.unmetered;
    }
    try {
      final res = await _deviceChannel.invokeMapMethod<String, dynamic>('getNetworkStatus');
      if (res != null) {
        return WebDavNetworkStatus(
          isConnected: res['isConnected'] != false,
          isWifiOrEthernet: res['isWifiOrEthernet'] == true,
          isMetered: res['isMetered'] == true,
        );
      }
    } catch (_) {
      // 测试环境或非 Android 宿主机缺少插件时降级为不阻断
    }
    return WebDavNetworkStatus.unmetered;
  }

  /// 检查自动同步（拉取/推送）是否被当前网络与 Wi-Fi 策略允许
  static Future<({bool allowed, String reason})> canAutoSync(WebDavConfig config) async {
    final trimmedUrl = config.url.trim();
    if (trimmedUrl.isEmpty) {
      return (allowed: false, reason: '未配置 WebDAV 地址');
    }
    if (isLoopbackUrl(trimmedUrl)) {
      return (allowed: true, reason: 'local loopback');
    }
    final status = await queryStatus();
    if (!status.isConnected) {
      return (allowed: false, reason: '当前无可用网络连接');
    }
    if (config.wifiOnly && (!status.isWifiOrEthernet || status.isMetered)) {
      return (allowed: false, reason: '已开启「仅 Wi-Fi 自动同步」，当前处于移动/计费网络，已暂停自动同步以节省流量');
    }
    return (allowed: true, reason: 'ok');
  }
}
