import 'dart:async';
import 'dart:io';
import 'agent_hiker_http_bridge.dart';
import 'app_command_bus.dart';
import 'local_agent_mcp_server.dart';

/// 可选海阔 `52020` 传统端口兼容服务
///
/// 用于兼容 `scraper-service`、`push_to_hiker` 及经典海阔 PC 工具的无令牌 HTTP 开发协议，
/// 并支持从根路径 `/` 与 `/ruleEdit` 直接打开网页规则编辑器。
/// 默认处于关闭状态（由 [AppSettings.enableHiker52020Server] 控制），开启局域网模式时绑定 `0.0.0.0`。
class HikerLegacy52020Server {
  static final HikerLegacy52020Server instance = HikerLegacy52020Server(
    bus: AppCommandBus.instance,
  );

  static const int defaultPort = 52020;

  final AppCommandBus bus;
  final AgentHikerHttpBridge hikerBridge;
  final Future<void> Function(
    HttpRequest req, {
    bool enforceAuth,
    bool allowRootWebEditor,
    AgentHikerHttpBridge? hikerBridgeOverride,
  })? _customRequestDispatcher;

  late final LocalAgentMcpServer _fallbackMcpHandler = LocalAgentMcpServer(
    bus: bus,
    hikerBridge: hikerBridge,
  );

  HttpServer? _server;
  int _boundPort = defaultPort;
  bool _allowLan = false;
  bool _starting = false;

  HikerLegacy52020Server({
    required this.bus,
    AgentHikerHttpBridge? hikerBridge,
    Future<void> Function(
      HttpRequest req, {
      bool enforceAuth,
      bool allowRootWebEditor,
      AgentHikerHttpBridge? hikerBridgeOverride,
    })? requestDispatcher,
  })  : hikerBridge = hikerBridge ?? AgentHikerHttpBridge(bus: bus),
        _customRequestDispatcher = requestDispatcher;

  bool get isRunning => _server != null;
  int get port => _boundPort;
  bool get allowLan => _allowLan;

  String get localLoopbackUrl => 'http://127.0.0.1:$_boundPort';
  String get localWebEditorUrl => 'http://127.0.0.1:$_boundPort/ruleEdit';

  /// 启动海阔 `52020` 传统端口服务（`allowLan == false` 仅监听 `127.0.0.1`）
  Future<bool> start({
    bool allowLan = false,
    int preferredPort = defaultPort,
    bool fallbackOnPortBusy = true,
  }) async {
    if (_starting) return isRunning;
    if (_server != null && _allowLan == allowLan) {
      if (preferredPort == defaultPort || _boundPort == preferredPort) {
        return true;
      }
    }
    _starting = true;
    try {
      await stop();
      _allowLan = allowLan;
      final bindAddress =
          allowLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;

      HttpServer server;
      try {
        server = await HttpServer.bind(bindAddress, preferredPort, shared: true);
      } on SocketException {
        if (!fallbackOnPortBusy && preferredPort != 0) {
          rethrow;
        }
        server = await HttpServer.bind(bindAddress, 0, shared: true);
      }

      _server = server;
      _boundPort = server.port;
      server.listen(
        (req) => unawaited(_dispatch(req)),
        onError: (_) {},
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      _starting = false;
    }
  }

  Future<void> _dispatch(HttpRequest req) async {
    final handler = _customRequestDispatcher ?? _fallbackMcpHandler.handleHttpRequest;
    await handler(
      req,
      enforceAuth: false,
      allowRootWebEditor: true,
      hikerBridgeOverride: hikerBridge,
    );
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    }
  }
}
