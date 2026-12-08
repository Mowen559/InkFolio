import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../domain/models/col_type.dart';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../market/rule_import_service.dart';
import '../rules/hiker_rule_normalizer.dart';
import 'agent_hiker_web_editor_html.dart';
import 'agent_js_file_store.dart';
import 'agent_models.dart';
import 'agent_rule_query_handlers.dart';
import 'app_command_bus.dart';

/// 兼容海阔视界局域网开发协议（含 52020 / `.js` 插件 / `/refreshRules`）的 HTTP 路由与网页编辑器桥接器
///
/// 静态 HTML 外壳不含任何业务或规则数据，可直接由浏览器打开；
/// `18100` 端口上全部数据读写、校验、试跑与保存接口严格受 [LocalAgentMcpServer] 配对令牌保护，
/// 可选 `52020` 传统端口与浏览器跨域访问共享同一套路由实现。
class AgentHikerHttpBridge {
  final AppCommandBus bus;
  final AgentJsFileStore jsFileStore;
  final Future<void> Function()? onRefreshRules;

  const AgentHikerHttpBridge({
    required this.bus,
    this.jsFileStore = const AgentJsFileStore(),
    this.onRefreshRules,
  });

  /// 为浏览器端与跨端请求附加统一 CORS 响应头
  static void applyCorsHeaders(HttpResponse response) {
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Content-Type, Authorization, Mcp-Session-Id, Accept',
    );
    response.headers.set('Access-Control-Expose-Headers', 'Mcp-Session-Id');
  }

  /// 处理浏览器 CORS 预检请求（预检请求不携带 Authorization，必须在鉴权前放行）
  static bool tryHandleCorsPreflight(HttpRequest req) {
    applyCorsHeaders(req.response);
    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      unawaited(req.response.close());
      return true;
    }
    return false;
  }

  /// 提供离线自包含海阔规则网页编辑器 HTML（仅返回零敏感数据的静态页面外壳）
  Future<bool> tryServeWebEditorShell(
    HttpRequest req, {
    bool allowRootAlias = false,
  }) async {
    final path = req.uri.path;
    final isEditorRoute = path == '/ruleEdit' || path == '/rule-editor' || (allowRootAlias && path == '/');
    if (req.method == 'GET' && isEditorRoute) {
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      req.response.write(AgentHikerWebEditorHtml.renderPage());
      unawaited(req.response.close());
      return true;
    }
    return false;
  }

  Future<bool> tryHandle(HttpRequest req) async {
    final path = req.uri.path;
    if (req.method == 'GET' && path == '/test') {
      _writeRawText(req, HttpStatus.ok, 'ok');
      return true;
    }

    if ((req.method == 'GET' || req.method == 'POST') && path == '/refreshRules') {
      await _triggerRefreshRules();
      _writeRawJson(req, HttpStatus.ok, {'isSuccess': true});
      return true;
    }

    if (req.method == 'GET' && path == '/getAllRuleTitles') {
      final rules = await bus.dataSource.loadRules();
      _writeRawJson(req, HttpStatus.ok, rules.map((r) => r.title).toList());
      return true;
    }

    if (req.method == 'GET' && path == '/getColTypes') {
      _writeRawJson(
        req,
        HttpStatus.ok,
        ArticleColType.values.map((e) => e.code).toList(),
      );
      return true;
    }

    if ((req.method == 'GET' || req.method == 'POST') && path == '/getRuleContent') {
      final title = await _extractTitleParam(req);
      final res = await bus.dispatch(AgentInvocation(
        tool: 'get_rule',
        args: {'title': title},
      ));
      if (res.status == AgentResultStatus.ok && res.data['rule'] != null) {
        _writeRawJson(req, HttpStatus.ok, res.data['rule']);
      } else {
        _writeRawText(req, HttpStatus.ok, '');
      }
      return true;
    }

    if ((req.method == 'GET' || req.method == 'POST') && path == '/checkRuleExist') {
      final title = await _extractTitleParam(req);
      final rules = await bus.dataSource.loadRules();
      final exists = rules.any((r) => r.title == title);
      _writeRawText(req, HttpStatus.ok, exists ? 'true' : 'false');
      return true;
    }

    if (req.method == 'POST' && path == '/saveRule') {
      final body = await _readBodyMap(req);
      if (body == null) {
        _writeRawJson(req, HttpStatus.badRequest, {
          'isSuccess': false,
          'errorMsg': '解析数据失败，请求体必须为合法 JSON 对象',
        });
        return true;
      }
      final res = await AgentRuleQueryHandlers(dataSource: bus.dataSource).saveRuleLegacy({'rule': body});
      if (res.status == AgentResultStatus.ok) {
        _writeRawJson(req, HttpStatus.ok, {
          'isSuccess': true,
          'protection': 'legacy-unprotected',
          'id': res.data['id'],
          'title': res.data['title'],
          'version': res.data['version'] ?? HikerRuleNormalizer.parseIntVersion('${body['version']}'),
          'warnings': res.data['warnings'] ?? const [],
        });
      } else {
        _writeRawJson(req, HttpStatus.ok, {
          'isSuccess': false,
          'errorMsg': res.message ?? '保存规则失败',
        });
      }
      return true;
    }

    if (req.method == 'GET' && path == '/getAllJsTitles') {
      _writeRawJson(req, HttpStatus.ok, jsFileStore.listJsTitles());
      return true;
    }

    if ((req.method == 'GET' || req.method == 'POST') && path == '/getJsContent') {
      final name = await _extractParam(req, 'name');
      try {
        final content = jsFileStore.readJsContent(name);
        _writeRawText(req, HttpStatus.ok, content);
      } on FormatException catch (e) {
        _writeRawJson(req, HttpStatus.badRequest, {
          'isSuccess': false,
          'errorMsg': e.message,
        });
      }
      return true;
    }

    if (req.method == 'POST' && path == '/saveJs') {
      final body = await _readBodyMap(req);
      if (body == null) {
        _writeRawJson(req, HttpStatus.badRequest, {
          'isSuccess': false,
          'errorMsg': '解析数据失败，请求体必须为合法 JSON 对象',
        });
        return true;
      }
      final name = body['name']?.toString() ?? '';
      final content = body['content']?.toString() ?? '';
      final saved = jsFileStore.saveJsContent(name, content);
      if (!saved.success) {
        _writeRawJson(req, HttpStatus.badRequest, {
          'isSuccess': false,
          'errorMsg': saved.error ?? '保存 JS 文件失败',
        });
        return true;
      }
      _writeRawJson(req, HttpStatus.ok, {
        'isSuccess': true,
        'name': saved.name,
      });
      return true;
    }

    return false;
  }

  Future<void> _triggerRefreshRules() async {
    if (onRefreshRules != null) {
      await onRefreshRules!.call();
      return;
    }
    EngineFileSystemBridge.invalidateDirCache(
      null,
      jsFileStore.ruleFilesDirectoryOverride,
    );
    if (AppDatabase.isInitialized) {
      try {
        await AppDatabase.instance.clearAllRuleCaches();
      } catch (_) {}
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
  }

  Future<String> _extractTitleParam(HttpRequest req) => _extractParam(req, 'title');

  Future<String> _extractParam(HttpRequest req, String key) async {
    final queryVal = req.uri.queryParameters[key]?.trim() ?? '';
    if (queryVal.isNotEmpty) return queryVal;
    if (req.method == 'POST') {
      final body = await _readBodyMap(req);
      return body?[key]?.toString().trim() ?? '';
    }
    return '';
  }

  Future<Map<String, dynamic>?> _readBodyMap(HttpRequest req) async {
    try {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  void _writeRawJson(HttpRequest req, int statusCode, Object? payload) {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(payload));
    unawaited(req.response.close());
  }

  void _writeRawText(HttpRequest req, int statusCode, String text) {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.text;
    req.response.write(text);
    unawaited(req.response.close());
  }
}
