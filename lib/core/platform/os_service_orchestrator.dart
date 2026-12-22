import 'package:flutter/foundation.dart';
import '../agent/local_agent_mcp_server.dart';
import '../device/device_style_profile.dart';
import '../player/local_media_proxy_service.dart';
import '../sync/lan_sync_service.dart';

@immutable
class OsLocalServiceStatus {
  final String id;
  final String label;
  final bool running;
  final int? port;
  final String? lastError;

  const OsLocalServiceStatus({
    required this.id,
    required this.label,
    required this.running,
    this.port,
    this.lastError,
  });
}

/// 桌面端内置本地服务状态观测与启停调度器（移动与 TV 自动屏蔽）。
class OsServiceOrchestrator extends ChangeNotifier {
  OsServiceOrchestrator._();
  static final OsServiceOrchestrator instance = OsServiceOrchestrator._();

  final Map<String, String> _lastErrors = {};

  @visibleForTesting
  List<OsLocalServiceStatus> Function()? debugSnapshotOverride;
  @visibleForTesting
  Future<void> Function(String id, bool targetRunning)? debugToggleOverride;

  /// 按当前端画像返回可控本地服务列表；Mobile/TV 返回空列表以遵循隔离规范。
  List<OsLocalServiceStatus> snapshot({required DeviceStyleProfile profile}) {
    if (!profile.isDesktop) return const [];
    if (debugSnapshotOverride != null) return debugSnapshotOverride!();

    final mcp = LocalAgentMcpServer.instance;
    final lan = LanSyncService.instance;
    final proxy = LocalMediaProxyService.instance;
    return [
      OsLocalServiceStatus(
        id: 'mcp_gateway',
        label: 'MCP 网关',
        running: mcp.isRunning,
        port: mcp.isRunning ? mcp.port : null,
        lastError: _lastErrors['mcp_gateway'],
      ),
      OsLocalServiceStatus(
        id: 'lan_sync',
        label: '局域网互传',
        running: lan.isRunning,
        port: lan.isRunning ? lan.port : null,
        lastError: _lastErrors['lan_sync'],
      ),
      OsLocalServiceStatus(
        id: 'media_proxy',
        label: '媒体代理',
        running: proxy.isRunning,
        port: proxy.isRunning ? proxy.port : null,
        lastError: _lastErrors['media_proxy'],
      ),
    ];
  }

  /// 一键启停指定内置本地服务。
  Future<void> setServiceRunning(
    String id,
    bool targetRunning, {
    required DeviceStyleProfile profile,
  }) async {
    if (!profile.isDesktop) return;
    _lastErrors.remove(id);
    try {
      if (debugToggleOverride != null) {
        await debugToggleOverride!(id, targetRunning);
        notifyListeners();
        return;
      }
      switch (id) {
        case 'mcp_gateway':
          if (targetRunning) {
            await LocalAgentMcpServer.instance.start();
          } else {
            await LocalAgentMcpServer.instance.stop();
          }
          break;
        case 'lan_sync':
          if (targetRunning) {
            await LanSyncService.instance.startServer();
          } else {
            await LanSyncService.instance.stopServer();
          }
          break;
        case 'media_proxy':
          if (targetRunning) {
            await LocalMediaProxyService.instance.start();
          } else {
            await LocalMediaProxyService.instance.stop();
          }
          break;
      }
    } catch (e) {
      _lastErrors[id] = '$e';
    }
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    _lastErrors.clear();
    debugSnapshotOverride = null;
    debugToggleOverride = null;
  }
}
