import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../kernel/mcp_contribution_bridge.dart';
import 'agent_hiker_http_bridge.dart';
import 'agent_models.dart';
import 'app_command_bus.dart';
import 'mcp_prompt_catalog.dart';
import 'mcp_rule_dev_resources.dart';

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
  final AgentHikerHttpBridge _hikerBridge;
  HttpServer? _server;
  int _port = 18100;
  bool _allowLan = false;
  String _pairingToken = '';
  bool _starting = false;
  List<String> _lanIps = const [];
  VoidCallback? onUnexpectedClose;

  LocalAgentMcpServer({
    required this.bus,
    AgentHikerHttpBridge? hikerBridge,
  }) : _hikerBridge = hikerBridge ?? AgentHikerHttpBridge(bus: bus);

  bool get isRunning => _server != null;
  int get port => _port;
  bool get allowLan => _allowLan;
  String get bindAddress => _allowLan ? '0.0.0.0' : '127.0.0.1';
  List<String> get lanIps => List.unmodifiable(_lanIps);
  String? get primaryLanIp => _lanIps.isNotEmpty ? _lanIps.first : null;
  String get mcpEndpoint => buildEndpointUrl();
  String get webRuleEditorEndpoint => buildWebEditorUrl();

  /// 构建可直接访问并复制的完整 MCP 端点地址（局域网模式下返回真实局域网 IPv4）
  String buildEndpointUrl({String? lanIp, bool? allowLanOverride}) {
    final useLan = allowLanOverride ?? _allowLan;
    if (!useLan) return 'http://127.0.0.1:$_port/mcp';
    final chosen = (lanIp != null && lanIp.trim().isNotEmpty) ? lanIp.trim() : primaryLanIp;
    final host = (chosen != null && chosen.isNotEmpty) ? chosen : '127.0.0.1';
    return 'http://$host:$_port/mcp';
  }

  /// 构建海阔网页规则编辑器访问地址（局域网开启时返回真实局域网 IPv4 /ruleEdit）
  String buildWebEditorUrl({
    String? lanIp,
    bool? allowLanOverride,
    String? token,
  }) {
    final useLan = allowLanOverride ?? _allowLan;
    final chosen = (lanIp != null && lanIp.trim().isNotEmpty) ? lanIp.trim() : primaryLanIp;
    final host = useLan && chosen != null && chosen.isNotEmpty ? chosen : '127.0.0.1';
    final base = 'http://$host:$_port/ruleEdit';
    final cleanToken = token?.trim() ?? '';
    if (useLan && cleanToken.isNotEmpty) {
      return '$base?token=${Uri.encodeQueryComponent(cleanToken)}';
    }
    return base;
  }

  /// 对网卡 IPv4 候选列表去重、过滤回环与链路本地地址，并按常见局域网段优先级排序
  static List<String> rankLanIps(Iterable<String> rawIps) {
    final unique = <String>{};
    for (final raw in rawIps) {
      final ip = raw.trim();
      if (ip.isEmpty || ip == '0.0.0.0' || ip.startsWith('127.') || ip.startsWith('169.254.')) {
        continue;
      }
      unique.add(ip);
    }
    int priority(String ip) {
      if (ip.startsWith('192.168.')) return 0;
      if (ip.startsWith('10.')) return 1;
      final parts = ip.split('.');
      if (parts.length == 4 && parts[0] == '172') {
        final second = int.tryParse(parts[1]) ?? -1;
        if (second >= 16 && second <= 31) return 2;
      }
      return 3;
    }

    final sorted = unique.toList()
      ..sort((a, b) {
        final cmp = priority(a).compareTo(priority(b));
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    return sorted;
  }

  /// 探测并缓存本机可用局域网 IPv4 地址列表
  Future<List<String>> refreshLanIps() async {
    final found = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final nic in interfaces) {
        for (final addr in nic.addresses) {
          if (!addr.isLoopback) found.add(addr.address);
        }
      }
    } catch (_) {}
    _lanIps = rankLanIps(found);
    notifyListeners();
    return lanIps;
  }

  /// 启动或平滑重载（配置变化时安全重绑）
  Future<void> start({
    bool allowLan = false,
    String pairingToken = '',
    int preferredPort = 18100,
  }) async {
    if (_starting) return;
    if (_server != null && _allowLan == allowLan && _pairingToken == pairingToken) {
      if (allowLan && _lanIps.isEmpty) {
        await refreshLanIps();
      }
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
      bound.listen(
        _handleRequest,
        onError: (e) {
          debugPrint('[LocalAgentMcpServer] HTTP 连接异常: $e');
        },
        onDone: () {
          if (identical(_server, bound)) {
            _server = null;
            notifyListeners();
            onUnexpectedClose?.call();
          }
        },
      );
      if (allowLan) {
        await refreshLanIps();
      } else {
        notifyListeners();
      }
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
    await handleHttpRequest(req);
  }

  List<Map<String, dynamic>> _listAllToolsJson() {
    final builtin = AgentToolCatalog.tools.map((t) => t.toMcpJson()).toList();
    final reserved = AgentToolCatalog.tools.map((t) => t.name).toSet();
    final dynamicTools = McpContributionBridge.instance
        .resolveTools(reservedNames: reserved)
        .map((e) => e.toMcpJson())
        .toList();
    return [...builtin, ...dynamicTools];
  }

  Future<AgentResult> _dispatchUnified(AgentInvocation invocation) async {
    if (AgentToolCatalog.findByName(invocation.tool) != null) {
      return bus.dispatch(invocation);
    }
    final reserved = AgentToolCatalog.tools.map((t) => t.name).toSet();
    if (McpContributionBridge.instance.findByExposedName(invocation.tool, reservedNames: reserved) != null) {
      final res = await McpContributionBridge.instance.invokeTool(
        invocation.tool,
        invocation.args,
        reservedNames: reserved,
      );
      if (res['ok'] == true) {
        return AgentResult.ok(data: res['data']);
      }
      return AgentResult.error(
        '${res['errorCode'] ?? AgentErrorCode.executionFailed}',
        '${res['message'] ?? '动态工具执行失败'}',
      );
    }
    return bus.dispatch(invocation);
  }

  /// 处理单次 HTTP / MCP / Web IDE 请求（可由 52020 兼容端口复用核心协议）
  Future<void> handleHttpRequest(
    HttpRequest req, {
    bool enforceAuth = true,
    bool allowRootWebEditor = false,
    AgentHikerHttpBridge? hikerBridgeOverride,
  }) async {
    try {
      if (AgentHikerHttpBridge.tryHandleCorsPreflight(req)) {
        return;
      }
      final bridge = hikerBridgeOverride ?? _hikerBridge;
      if (await bridge.tryServeWebEditorShell(
        req,
        allowRootAlias: allowRootWebEditor,
      )) {
        return;
      }
      if (enforceAuth && !_isAuthorized(req)) {
        _writeJson(req, HttpStatus.unauthorized, {
          'status': 'ERROR',
          'errorCode': AgentErrorCode.unauthorized,
          'message': '局域网 AI 访问需要有效的 Bearer Token 鉴权',
        });
        return;
      }

      final path = req.uri.path;
      if (req.method == 'GET' && path == '/health') {
        final tools = _listAllToolsJson();
        _writeJson(req, HttpStatus.ok, {
          'status': 'ok',
          'port': _port,
          'allowLan': _allowLan,
          'toolsCount': tools.length,
        });
        return;
      }
      if (req.method == 'GET' && path == '/api/agent/tools') {
        _writeJson(req, HttpStatus.ok, {
          'tools': _listAllToolsJson(),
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
      if (await bridge.tryHandle(req)) {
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
    final result = await _dispatchUnified(AgentInvocation.fromJson(body));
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
    final isNotification = !rpc.containsKey('id') || (id == null && method.startsWith('notifications/'));
    if (isNotification) {
      req.response.statusCode = HttpStatus.accepted;
      unawaited(req.response.close());
      return;
    }
    final params = rpc['params'] is Map ? Map<String, dynamic>.from(rpc['params'] as Map) : const <String, dynamic>{};

    switch (method) {
      case 'ping':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, const {}));
      case 'initialize':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'protocolVersion': '2024-11-05',
          'capabilities': {'tools': {}, 'resources': {}, 'prompts': {}},
          'serverInfo': {'name': 'deepcloud-mobile-agent', 'version': '1.0.0'},
          'instructions': McpPromptCatalog.serverInstructions,
        }));
      case 'prompts/list':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'prompts': McpPromptCatalog.descriptors,
        }));
      case 'prompts/get':
        final promptName = params['name']?.toString().trim() ?? '';
        final rawPromptArgs = params['arguments'];
        final promptArgs = rawPromptArgs is Map
            ? Map<String, dynamic>.from(rawPromptArgs)
            : const <String, dynamic>{};
        final promptPayload = McpPromptCatalog.getPrompt(promptName, promptArgs);
        if (promptPayload == null) {
          _writeJson(req, HttpStatus.ok, _rpcError(id, -32602, 'Unknown prompt name: $promptName'));
        } else {
          _writeJson(req, HttpStatus.ok, _rpcResult(id, promptPayload));
        }
      case 'resources/list':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'resources': McpRuleDevResources.descriptors,
        }));
      case 'resources/read':
        final uri = params['uri']?.toString().trim() ?? '';
        final markdown = McpRuleDevResources.readMarkdown(
          uri,
          errorLogService: bus.errorLogService,
        );
        if (markdown == null) {
          _writeJson(req, HttpStatus.ok, _rpcError(id, -32602, 'Unknown resource uri: $uri'));
        } else {
          _writeJson(req, HttpStatus.ok, _rpcResult(id, {
            'contents': [
              {
                'uri': uri,
                'mimeType': 'text/markdown',
                'text': markdown,
              },
            ],
          }));
        }
      case 'tools/list':
        _writeJson(req, HttpStatus.ok, _rpcResult(id, {
          'tools': _listAllToolsJson(),
        }));
      case 'tools/call':
        final name = params['name']?.toString().trim() ?? '';
        final rawArgs = params['arguments'];
        final args = rawArgs is Map ? Map<String, dynamic>.from(rawArgs) : const <String, dynamic>{};
        final result = await _dispatchUnified(AgentInvocation(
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
