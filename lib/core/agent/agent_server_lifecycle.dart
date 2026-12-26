import 'dart:async';
import 'package:flutter/widgets.dart';
import '../config/app_settings.dart';
import '../toolkits/lan_rpc_host_helper.dart';
import 'hiker_legacy_52020_server.dart';
import 'local_agent_mcp_server.dart';

typedef KeepaliveStarter = Future<bool> Function(int port, {required String owner});
typedef KeepaliveStopper = Future<void> Function({required String owner});

/// 端侧 MCP 网关生命周期与后台保活管理器
///
/// 支持前台活跃、媒体播放保活，以及通过 [AppSettings.enableAgentMcpBackgroundKeepAlive]
/// 在手机切出后台时保持监听并联动 Android `LanKeepaliveService` 前台保活服务。
class AgentServerLifecycle with WidgetsBindingObserver {
  static final AgentServerLifecycle instance = AgentServerLifecycle(
    server: LocalAgentMcpServer.instance,
    settings: AppSettings.instance,
  );

  static const String mcpKeepaliveOwner = 'mcp';
  static const String legacy52020KeepaliveOwner = 'hiker_52020';

  final LocalAgentMcpServer server;
  final HikerLegacy52020Server legacy52020Server;
  final AppSettings settings;
  final KeepaliveStarter _startKeepalive;
  final KeepaliveStopper _stopKeepalive;
  bool Function()? isMediaPlayingProvider;

  bool _attached = false;
  bool _isForeground = true;
  bool _mcpKeepaliveActive = false;
  bool _legacyKeepaliveActive = false;
  bool _syncing = false;
  bool _pendingResync = false;
  DateTime? _lastAutoRecoverAt;

  AgentServerLifecycle({
    required this.server,
    required this.settings,
    HikerLegacy52020Server? legacy52020Server,
    this.isMediaPlayingProvider,
    KeepaliveStarter? startKeepalive,
    KeepaliveStopper? stopKeepalive,
  })  : legacy52020Server =
            legacy52020Server ?? HikerLegacy52020Server(bus: server.bus),
        _startKeepalive = startKeepalive ??
            ((int port, {required String owner}) =>
                LanRpcHostHelper.startAndroidKeepalive(port, owner: owner)),
        _stopKeepalive = stopKeepalive ??
            (({required String owner}) =>
                LanRpcHostHelper.stopAndroidKeepalive(owner: owner));

  bool get isForeground => _isForeground;
  bool get isKeepaliveActive => _mcpKeepaliveActive || _legacyKeepaliveActive;

  bool get shouldKeepAliveInBackground =>
      settings.enableAgentMcpBackgroundKeepAlive ||
      (isMediaPlayingProvider?.call() ?? false);

  bool get shouldKeepAlive =>
      settings.enableAgentMcpServer &&
      (_isForeground || shouldKeepAliveInBackground);

  /// 绑定应用与设置监听，并按当前状态立即同步服务启停与异常掉线自愈
  Future<void> attach({bool Function()? isMediaPlaying}) async {
    if (isMediaPlaying != null) {
      isMediaPlayingProvider = isMediaPlaying;
    }
    if (!_attached) {
      WidgetsBinding.instance.addObserver(this);
      settings.addListener(_onSettingsChanged);
      server.onUnexpectedClose = _handleUnexpectedServerClose;
      _attached = true;
    }
    await syncServerState();
  }

  Future<void> detach() async {
    if (_attached) {
      WidgetsBinding.instance.removeObserver(this);
      settings.removeListener(_onSettingsChanged);
      server.onUnexpectedClose = null;
      _attached = false;
    }
    await server.stop();
    await legacy52020Server.stop();
    await _releaseAllKeepaliveOwners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(handleLifecycleState(state));
  }

  /// 处理生命周期状态变迁（供观察者回调与单元测试直接调用）
  Future<void> handleLifecycleState(AppLifecycleState state) async {
    final prevForeground = _isForeground;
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
    // 从后台回到前台时刷新局域网 IP，防止切换 Wi-Fi 后复制旧地址
    if (!prevForeground && _isForeground && server.isRunning && server.allowLan) {
      unawaited(server.refreshLanIps());
    }
  }

  /// 媒体后台播放状态变更时调用（如音频暂停后退后台可按需释放端口）
  Future<void> notifyMediaActivityChanged() => syncServerState();

  void _onSettingsChanged() {
    unawaited(syncServerState());
  }

  void _handleUnexpectedServerClose() {
    if (!shouldKeepAlive) return;
    final now = DateTime.now();
    if (_lastAutoRecoverAt != null &&
        now.difference(_lastAutoRecoverAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastAutoRecoverAt = now;
    unawaited(syncServerState());
  }

  /// 串行化同步 MCP/52020 Socket 与 Android 前台保活 owner 状态，消除快速前后台切换竞态
  Future<void> syncServerState() async {
    if (_syncing) {
      _pendingResync = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _pendingResync = false;
        await _applyDesiredState();
      } while (_pendingResync);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _applyDesiredState() async {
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
      await _syncAndroidKeepalive();
    } else {
      await server.stop();
      await legacy52020Server.stop();
      await _releaseAllKeepaliveOwners();
    }
  }

  Future<void> _syncAndroidKeepalive() async {
    final wantMcpKeepalive =
        settings.enableAgentMcpBackgroundKeepAlive && server.isRunning;
    if (wantMcpKeepalive) {
      await _startKeepalive(server.port, owner: mcpKeepaliveOwner);
      _mcpKeepaliveActive = true;
    } else if (_mcpKeepaliveActive) {
      await _stopKeepalive(owner: mcpKeepaliveOwner);
      _mcpKeepaliveActive = false;
    }

    final wantLegacyKeepalive = settings.enableAgentMcpBackgroundKeepAlive &&
        settings.enableHiker52020Server &&
        legacy52020Server.isRunning;
    if (wantLegacyKeepalive) {
      await _startKeepalive(
        legacy52020Server.port,
        owner: legacy52020KeepaliveOwner,
      );
      _legacyKeepaliveActive = true;
    } else if (_legacyKeepaliveActive) {
      await _stopKeepalive(owner: legacy52020KeepaliveOwner);
      _legacyKeepaliveActive = false;
    }
  }

  Future<void> _releaseAllKeepaliveOwners() async {
    if (_mcpKeepaliveActive) {
      await _stopKeepalive(owner: mcpKeepaliveOwner);
      _mcpKeepaliveActive = false;
    }
    if (_legacyKeepaliveActive) {
      await _stopKeepalive(owner: legacy52020KeepaliveOwner);
      _legacyKeepaliveActive = false;
    }
  }
}
