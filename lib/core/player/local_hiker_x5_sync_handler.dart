import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../network/http_client.dart';

typedef X5LazyRuleSyncEvaluator = Future<String> Function({
  required String lazyExpr,
  required String currentUrl,
  String? inputOverride,
  String? ruleTitle,
});

/// 供 `InAppWebView` 内 `data:text/html` / `about:blank` / Hiker X5 页面通过同步 XHR
/// 绕过 Chromium CORS 并同步执行 `fba.fetch` / `parseLazyRule` / 变量与沙箱文件读写。
class LocalHikerX5SyncHandler {
  LocalHikerX5SyncHandler._();

  static X5LazyRuleSyncEvaluator? lazyRuleEvaluator;

  static Future<bool> tryHandle(HttpRequest request) async {
    final path = request.uri.path;
    if (path == '/__hiker_sandbox') {
      final res = request.response;
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      res.write('<!DOCTYPE html><html><head><meta charset="utf-8"></head><body></body></html>');
      await res.close();
      return true;
    }
    if (path != '/__hiker_sync') return false;
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', '*');
    res.headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
    res.headers.set('Access-Control-Allow-Private-Network', 'true');
    res.headers.set('Access-Control-Max-Age', '86400');
    if (request.method.toUpperCase() == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return true;
    }
    try {
      final rawBody = await utf8.decoder.bind(request).join();
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map) {
        return _writeJson(res, {'ok': false, 'value': ''});
      }
      final payload = Map<String, dynamic>.from(decoded);
      final action = '${payload['action'] ?? ''}';
      final ruleTitle = payload['ruleTitle']?.toString().trim();
      debugPrint('[LocalHikerX5SyncHandler] action=$action rule=$ruleTitle');

      switch (action) {
        case 'fetch':
          final out = await _handleFetch(payload);
          return _writeJson(res, {'ok': true, 'value': out});
        case 'parseLazyRule':
          final evaluator = lazyRuleEvaluator;
          if (evaluator == null) return _writeJson(res, {'ok': false, 'value': ''});
          final out = await evaluator(
            lazyExpr: '${payload['ruleStr'] ?? ''}',
            currentUrl: '${payload['currentUrl'] ?? ''}',
            inputOverride: payload['input']?.toString(),
            ruleTitle: ruleTitle,
          );
          return _writeJson(res, {'ok': true, 'value': out});
        case 'getVar':
          final key = '${payload['key'] ?? ''}'.trim();
          final def = '${payload['def'] ?? ''}';
          final val = await _readVar(key, ruleTitle: ruleTitle, def: def);
          return _writeJson(res, {'ok': true, 'value': val});
        case 'putVar':
          final key = '${payload['key'] ?? ''}'.trim();
          final val = '${payload['value'] ?? ''}';
          if (key.isNotEmpty) {
            final scoped = (ruleTitle != null && ruleTitle.isNotEmpty) ? '$ruleTitle@$key' : key;
            await AppDatabase.instance.putVar(scoped, val);
          }
          return _writeJson(res, {'ok': true, 'value': 'true'});
        case 'clearVar':
          final key = '${payload['key'] ?? ''}'.trim();
          if (key.isNotEmpty) {
            final scoped = (ruleTitle != null && ruleTitle.isNotEmpty) ? '$ruleTitle@$key' : key;
            await AppDatabase.instance.clearVar(scoped);
            await AppDatabase.instance.clearVar(key);
          }
          return _writeJson(res, {'ok': true, 'value': 'true'});
        case 'readFile':
          final p = '${payload['path'] ?? ''}'.trim();
          return _writeJson(res, {'ok': true, 'value': await _readFile(p, ruleTitle)});
        case 'fileExist':
          final p = '${payload['path'] ?? ''}'.trim();
          final exists = await _fileExists(p, ruleTitle);
          return _writeJson(res, {'ok': true, 'value': exists ? 'true' : 'false'});
        default:
          return _writeJson(res, {'ok': false, 'value': ''});
      }
    } catch (e) {
      debugPrint('[LocalHikerX5SyncHandler] error: $e');
      return _writeJson(res, {'ok': false, 'value': ''});
    }
  }

  static Future<String> _handleFetch(Map<String, dynamic> payload) async {
    final url = '${payload['url'] ?? ''}'.trim();
    if (url.isEmpty || url == 'hiker://empty') return '';
    if (url.startsWith('hiker://files/') || url.startsWith('file://')) {
      return _readFile(url, payload['ruleTitle']?.toString());
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) return '';
    final paramsRaw = payload['params'];
    final Map<String, dynamic> params = paramsRaw is Map
        ? Map<String, dynamic>.from(paramsRaw)
        : (paramsRaw is String && paramsRaw.trim().startsWith('{'))
            ? (jsonDecode(paramsRaw) as Map).map((k, v) => MapEntry('$k', v))
            : const {};
    final method = '${params['method'] ?? 'GET'}'.toUpperCase();
    final headers = <String, dynamic>{};
    if (params['headers'] is Map) {
      (params['headers'] as Map).forEach((k, v) {
        if (k != null && v != null) headers['$k'] = '$v';
      });
    }
    headers.putIfAbsent('User-Agent', () => AppHttpClient.defaultUa);
    try {
      final resp = await AppHttpClient.instance.dio.request<String>(
        url,
        data: params['body'],
        options: Options(
          method: method,
          headers: headers,
          responseType: ResponseType.plain,
          receiveTimeout: Duration(
            milliseconds: int.tryParse('${params['timeout'] ?? 15000}') ?? 15000,
          ),
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      return resp.data ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<String> _readVar(String key, {String? ruleTitle, String def = ''}) async {
    if (key.isEmpty) return def;
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final scoped = await AppDatabase.instance.getVar('$ruleTitle@$key');
      if (scoped != null && scoped.isNotEmpty) return scoped;
    }
    final global = await AppDatabase.instance.getVar(key);
    return (global != null && global.isNotEmpty) ? global : def;
  }

  static String _stripQueryAndHash(String rawPath) {
    var clean = rawPath.trim();
    final qIdx = clean.indexOf('?');
    if (qIdx != -1) clean = clean.substring(0, qIdx);
    final hIdx = clean.indexOf('#');
    if (hIdx != -1) clean = clean.substring(0, hIdx);
    return clean;
  }

  static Future<String> _readFile(String path, String? ruleTitle) async {
    if (path.isEmpty) return '';
    final clean = _stripQueryAndHash(path);
    final f = EngineFileSystemBridge.resolveReadableHikerFile(clean) ??
        EngineFileSystemBridge.resolveHikerFile(clean);
    if (f != null && f.existsSync()) {
      try {
        return f.readAsStringSync();
      } catch (_) {}
    }
    return _readVar(path, ruleTitle: ruleTitle);
  }

  static Future<bool> _fileExists(String path, String? ruleTitle) async {
    if (path.isEmpty) return false;
    final clean = _stripQueryAndHash(path);
    final f = EngineFileSystemBridge.resolveReadableHikerFile(clean) ??
        EngineFileSystemBridge.resolveHikerFile(clean);
    if (f != null && f.existsSync()) return true;
    return (await _readFile(path, ruleTitle)).isNotEmpty;
  }

  static Future<bool> _writeJson(HttpResponse res, Map<String, dynamic> body) async {
    res.statusCode = HttpStatus.ok;
    res.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
    res.write(jsonEncode(body));
    await res.close();
    return true;
  }
}
