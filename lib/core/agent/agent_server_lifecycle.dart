import 'dart:async';
import 'package:flutter/widgets.dart';
import '../config/app_settings.dart';
import 'hiker_legacy_52020_server.dart';
import 'local_agent_mcp_server.dart';

/// 按需存活的端侧 MCP 网关生命周期管理器
///
/// 前台活跃或后台仍有音视频播放时保活；普通挂起退后台时关闭 Socket 省电防泄漏。
class AgentServerLifecycle with WidgetsBindingObserver {
  static final AgentServerLifecycle instance = AgentServerLifecycle(
    server: LocalAgentMcpServer.instance,
    settings: AppSettings.instance,
  );

  final LocalAgentMcpServer server;
  final HikerLegacy52020Server legacy52020Server;
  final AppSettings settings;
  bool Function()? isMediaPlayingProvider;

  bool _attached = false;
  bool _isForeground = true;

  AgentServerLifecycle({
    required this.server,
    required this.settings,
    HikerLegacy52020Server? legacy52020Server,
    this.isMediaPlayingProvider,
  }) : legacy52020Server =
            legacy52020Server ?? HikerLegacy52020Server(bus: server.bus);

  bool get isForeground => _isForeground;
  bool get shouldKeepAlive =>
      settings.enableAgentMcpServer && (_isForeground || (isMediaPlayingProvider?.call() ?? false));

  /// 绑定应用与设置监听，并按当前状态立即同步服务启停
  Future<void> attach({bool Function()? isMediaPlaying}) async {
    if (isMediaPlaying != null) {
      isMediaPlayingProvider = isMediaPlaying;
    }
    if (!_attached) {
      WidgetsBinding.instance.addObserver(this);
      settings.addListener(_onSettingsChanged);
      _attached = true;
    }
    await syncServerState();
  }

  Future<void> detach() async {
    if (_attached) {
      WidgetsBinding.instance.removeObserver(this);
      settings.removeListener(_onSettingsChanged);
      _attached = false;
    }
    await server.stop();
    await legacy52020Server.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(handleLifecycleState(state));
  }

  /// 处理生命周期状态变迁（供观察者回调与单元测试直接调用）
  Future<void> handleLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        _isForeground = true;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _isForeground = false;
    }
    await syncServerState();
  }

  /// 媒体后台播放状态变更时调用（如音频暂停后退后台可立即释放端口）
  Future<void> notifyMediaActivityChanged() => syncServerState();

  void _onSettingsChanged() {
    unawaited(syncServerState());
  }

  Future<void> syncServerState() async {
    if (shouldKeepAlive) {
      await server.start(
        allowLan: settings.enableLanAgentBridge,
        pairingToken: settings.agentPairingToken,
      );
      if (settings.enableHiker52020Server) {
        await legacy52020Server.start(allowLan: settings.enableLanAgentBridge);
      } else {
        await legacy52020Server.stop();
      }
    } else {
      await server.stop();
      await legacy52020Server.stop();
    }
  }
}
