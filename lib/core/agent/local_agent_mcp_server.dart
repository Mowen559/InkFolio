import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'agent_models.dart';
import 'app_command_bus.dart';

/// 端侧轻量 MCP / HTTP RPC 网关 (LocalAgentMcpServer)
///
/// 安全契约：
/// 1. 默认仅绑定 127.0.0.1，拒绝外部网卡流量；
/// 2. 开启局域网模式时绑定 0.0.0.0 并强制校验 Authorization: Bearer <token>；
/// 3. 按需启停，支持端口冲突自动顺延。
class LocalAgentMcpServer extends ChangeNotifier {
  static final LocalAgentMcpServer instance = LocalAgentMcpServer(
    bus: AppCommandBus.instance,
  );

  final AppCommandBus bus;
  HttpServer? _server;
  int _port = 18100;
  bool _allowLan = false;
  String _pairingToken = '';
  bool _starting = false;

  LocalAgentMcpServer({required this.bus});

  bool get isRunning => _server != null;
  int get port => _port;
  bool get allowLan => _allowLan;
  String get bindAddress => _allowLan ? '0.0.0.0' : '127.0.0.1';
  String get mcpEndpoint => 'http://${_allowLan ? "<本机局域网IP>" : "127.0.0.1"}:$_port/mcp';

  /// 启动或平滑重载（配置变化时安全重绑）
  Future<void> start({
    bool allowLan = false,
    String pairingToken = '',
    int preferredPort = 18100,
  }) async {
    if (_starting) return;
    if (_server != null && _allowLan == allowLan && _pairingToken == pairingToken) {
      return;
    }

    _starting = true;
    try {
      await stop();
      _allowLan = allowLan;
      _pairingToken = pairingToken;

      final host = allowLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;
      HttpServer? bound;
      int candidatePort = preferredPort;
      for (var i = 0; i < 10; i++) {
        try {
          bound = await HttpServer.bind(host, candidatePort, shared: false);
          _port = bound.port;
          break;
        } on SocketException {
          candidatePort++;
        }
      }
      if (bound == null) {
        throw const SocketException('无法绑定可用的本地 MCP 端口');
      }
      _server = bound;
      bound.listen(_handleRequest, onError: (e) {
        debugPrint('[LocalAgentMcpServer] HTTP 连接异常: $e');
      });
      notifyListeners();
    } finally {
      _starting = false;
    }
  }

  /// 释放端口并停止监听
  Future<void> stop() async {
    final srv = _server;
    _server = null;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
      notifyListeners();
    }
  }

  bool _isAuthorized(HttpRequest req) {
    if (!_allowLan) return true;
    final expected = _pairingToken.trim();
    if (expected.isEmpty) return false;
    final auth = req.headers.value(HttpHeaders.authorizationHeader)?.trim() ?? '';
    return auth == 'Bearer $expected';
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      if (req.method == 'OPTIONS') {
        _writeJson(req, HttpStatus.noContent, const {});
        return;
      }
      if (!_isAuthorized(req)) {
        _writeJson(req, HttpStatus.unauthorized, {
          'status': 'ERROR',
          'errorCode': AgentErrorCode.unauthorized,
          'message': '局域网 AI 访问需要有效的 Bearer Token 鉴权',
        });
        return;
      }

      final path = req.uri.path;
      if (req.method == 'GET' && path == '/health') {
        _writeJson(req, HttpStatus.ok, {
          'status': 'ok',
          'port': _port,
          'allowLan': _allowLan,
          'toolsCount': AgentToolCatalog.tools.length,
        });
        return;
      }
      if (req.method == 'GET' && path == '/api/agent/tools') {
        _writeJson(req, HttpStatus.ok, {
          'tools': AgentToolCatalog.tools.map((t) => t.toMcpJson()).toList(),
        });
        return;
      }
      if (req.method == 'POST' && path == '/api/agent/invoke') {
        await _handleRestInvoke(req);
        return;
      }
      if (req.method == 'POST' && path == '/mcp') {
        await _handleMcpRpc(req);
        return;
      }

      _writeJson(req, HttpStatus.notFound, {
        'status': 'ERROR',
        'errorCode': AgentErrorCode.notFound,
        'message': '未知端点: $path',
      });
    } catch (e) {
      _writeJson(req, HttpStatus.internalServerError, {
        'status': 'ERROR',
        'errorCode': AgentErrorCode.executionFailed,
        'message': e.toString(),
      });
    }
  }

  Future<void> _handleRestInvoke(HttpRequest req) async {
    final body = await _readJsonBody(req);
    if (body == null) {
      _writeJson(req, HttpStatus.badRequest, {
        'status': 'ERROR',
        'errorCode': AgentErrorCode.invalidArgs,
        'message': '请求体必须为合法 JSON 对象',
      });
      return;
    }
    final result = await bus.dispatch(AgentInvocation.fromJson(body));
    _writeJson(req, HttpStatus.ok, result.toJson());
  }

  Future<void> _handleMcpRpc(HttpRequest req) async {
    final rpc = await _readJsonBody(req);
    if (rpc == null) {
      _writeJson(req, HttpStatus.badRequest, _rpcError(null, -32700, 'Parse error'));
      return;
    }
    final id = rpc['id'];
    final method = rpc['method']?.toString() ?? '';
    final params = rpc['params'] is Map ? Map<String, dynamic>.from(rpc['params'] as Map) : const <String, dynamic>{};

    switch (method) {
      case 'initialize':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'protocolVersion': '2024-11-05',
          'capabilities': {'tools': {}},
          'serverInfo': {'name': 'deepcloud-mobile-agent', 'version': '1.0.0'},
        }));
      case 'tools/list':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'tools': AgentToolCatalog.tools.map((t) => t.toMcpJson()).toList(),
        }));
      case 'tools/call':
        final name = params['name']?.toString().trim() ?? '';
        final rawArgs = params['arguments'];
        final args = rawArgs is Map ? Map<String, dynamic>.from(rawArgs) : const <String, dynamic>{};
        final result = await bus.dispatch(AgentInvocation(
          tool: name,
          args: args,
          channelMode: AgentChannelMode.interactive,
        ));
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'isError': result.status == AgentResultStatus.error,
          'content': [
            {'type': 'text', 'text': jsonEncode(result.toJson())},
          ],
          'structuredContent': result.toJson(),
        }));
      default:
        _writeJson(req, HttpStatus.ok, _rpcError(id, -32601, 'Method not found: $method'));
    }
  }

  Future<Map<String, dynamic>?> _readJsonBody(HttpRequest req) async {
    try {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _rpcResult(dynamic id, Map<String, dynamic> result) => {
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      };

  Map<String, dynamic> _rpcError(dynamic id, int code, String message) => {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };

  void _writeJson(HttpRequest req, int statusCode, Map<String, dynamic> payload) {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.json;
    if (statusCode != HttpStatus.noContent) {
      req.response.write(jsonEncode(payload));
    }
    unawaited(req.response.close());
  }
}
