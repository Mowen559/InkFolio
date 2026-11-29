import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../engine/js_engine/js_engine_runtime_factory.dart';
import 'tmdb_toolkit_service.dart';
import 'tvbox_live_parser.dart';
import 'widget_cheerio_shim.dart';
import 'widget_models.dart';
import 'widget_repository_store.dart';

/// Forward / CapyPlayer 组件跨端 QuickJS 安全沙箱执行器（桌面 + 移动通跑）
class WidgetSandboxRunner {
  WidgetSandboxRunner._();

  static String normalizeScriptSource(String raw) {
    var code = raw.replaceFirst(RegExp(r'^\uFEFF'), '');
    code = code.replaceAll(RegExp(r'^\s*export\s+(?=(?:const|let|var|async\s+function|function)\b)', multiLine: true), '');
    return code;
  }

  /// 静态与沙箱预检：提取 `WidgetMetadata` 并返回可持久化的 [ForwardWidgetEntry]
  static Future<ForwardWidgetEntry> parseAndInspectScript(
    String rawScript, {
    String sourceUrl = '',
    String? fallbackId,
  }) async {
    final code = normalizeScriptSource(rawScript);
    if (code.trim().isEmpty) {
      throw const FormatException('组件脚本内容为空');
    }
    final runtime = JsEngineRuntimeFactory.createSafeJsRuntime();
    try {
      const kvSnapshot = <String, String>{};
      runtime.evaluate(_buildRuntimeShim(kvSnapshot: kvSnapshot, dryRun: true));
      final evalRes = runtime.evaluate('''
        var module = { exports: {} };
        var exports = module.exports;
        $code
        ;JSON.stringify((function(){
          var meta = (typeof WidgetMetadata !== 'undefined' ? WidgetMetadata : null)
            || (module.exports && module.exports.WidgetMetadata)
            || globalThis.WidgetMetadata;
          if (!meta || typeof meta !== 'object') return null;
          return meta;
        })());
      ''');
      if (evalRes.isError) {
        throw FormatException('组件脚本语法或初始化异常: ${evalRes.stringResult}');
      }
      final rawStr = evalRes.stringResult.trim();
      if (rawStr.isEmpty || rawStr == 'null') {
        throw const FormatException('脚本未定义符合规范的 WidgetMetadata 对象');
      }
      final decoded = jsonDecode(rawStr);
      if (decoded is! Map) {
        throw const FormatException('WidgetMetadata 必须为对象');
      }
      final meta = Map<String, dynamic>.from(decoded);
      final rawId = '${meta['id'] ?? ''}'.trim();
      final id = rawId.isNotEmpty
          ? rawId
          : (fallbackId ?? TvBoxLiveParser.stableId('fwd_widget', sourceUrl.isNotEmpty ? sourceUrl : code));
      return ForwardWidgetEntry.fromMap({
        ...meta,
        'id': id,
        'sourceUrl': sourceUrl,
        'scriptCode': rawScript,
        'importedAtMs': DateTime.now().millisecondsSinceEpoch,
      });
    } finally {
      runtime.dispose();
    }
  }

  /// 从 URL（单个 `.js` 或 JSON 仓库清单）在线导入一个或多个 Forward / CapyPlayer 组件
  static Future<List<ForwardWidgetEntry>> importFromUrl(
    Dio dio,
    String url, {
    CancelToken? cancelToken,
  }) async {
    final cleanUrl = url.trim();
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      throw const FormatException('请输入有效的 http(s) 组件或仓库索引地址');
    }
    final resp = await dio.get<dynamic>(
      cleanUrl,
      cancelToken: cancelToken,
      options: Options(responseType: ResponseType.plain, sendTimeout: const Duration(seconds: 12), receiveTimeout: const Duration(seconds: 15), validateStatus: (_) => true),
    );
    final code = resp.statusCode ?? 0;
    if (code < 200 || code >= 300 || resp.data == null) {
      throw StateError('拉取组件失败: HTTP $code');
    }
    final text = resp.data.toString();
    final trimmed = text.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return _importManifestJson(dio, text, baseUrl: cleanUrl, cancelToken: cancelToken);
    }
    final entry = await parseAndInspectScript(text, sourceUrl: cleanUrl);
    await WidgetRepositoryStore.upsertWidget(entry);
    return [entry];
  }

  static Future<List<ForwardWidgetEntry>> _importManifestJson(
    Dio dio,
    String manifestText, {
    required String baseUrl,
    CancelToken? cancelToken,
  }) async {
    final decoded = jsonDecode(manifestText);
    List<dynamic> items = const [];
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map) {
      final raw = decoded['widgets'] ?? decoded['data'] ?? decoded['items'] ?? decoded['modules'];
      if (raw is List) items = raw;
    }
    final imported = <ForwardWidgetEntry>[];
    final baseUri = Uri.tryParse(baseUrl);
    for (final rawItem in items) {
      if (rawItem is! Map) continue;
      final item = Map<String, dynamic>.from(rawItem);
      final inlineCode = '${item['scriptCode'] ?? item['code'] ?? ''}'.trim();
      final rawItemUrl = '${item['url'] ?? item['scriptUrl'] ?? ''}'.trim();
      if (inlineCode.isNotEmpty) {
        final entry = await parseAndInspectScript(inlineCode, sourceUrl: rawItemUrl);
        await WidgetRepositoryStore.upsertWidget(entry);
        imported.add(entry);
        continue;
      }
      if (rawItemUrl.isEmpty) continue;
      final targetUri = baseUri != null ? baseUri.resolve(rawItemUrl).toString() : rawItemUrl;
      final r = await dio.get<String>(
        targetUri,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.plain, sendTimeout: const Duration(seconds: 12), receiveTimeout: const Duration(seconds: 15), validateStatus: (_) => true),
      );
      if ((r.statusCode ?? 0) >= 200 && (r.statusCode ?? 0) < 300 && r.data != null) {
        try {
          final entry = await parseAndInspectScript(r.data!, sourceUrl: targetUri);
          await WidgetRepositoryStore.upsertWidget(entry);
          imported.add(entry);
        } catch (_) {}
      }
    }
    return imported;
  }

  /// 在独立跨端 QuickJS 沙箱中执行指定组件模块函数并标准化输出
  static Future<List<Map<String, dynamic>>> runModule(
    ForwardWidgetEntry widget,
    String functionName, {
    Map<String, dynamic> params = const {},
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final runtime = JsEngineRuntimeFactory.createSafeJsRuntime();
    final kvMap = await WidgetRepositoryStore.loadWidgetKvMap(widget.id);
    final tmdbCfg = await TmdbToolkitService.loadConfig();
    final completer = Completer<dynamic>();
    var disposed = false;

    void finishOk(dynamic data) {
      if (!completer.isCompleted) completer.complete(data);
    }

    void finishErr(Object err) {
      if (!completer.isCompleted) completer.completeError(err);
    }

    runtime.onMessage('__widget_storage', (dynamic args) {
      if (disposed || args is! Map) return null;
      final op = '${args['op'] ?? ''}';
      final key = '${args['key'] ?? ''}';
      if (op == 'get') return kvMap[key];
      if (op == 'set') {
        final val = '${args['value'] ?? ''}';
        kvMap[key] = val;
        unawaited(WidgetRepositoryStore.saveWidgetKv(widget.id, key, val));
      } else if (op == 'remove') {
        kvMap.remove(key);
        unawaited(WidgetRepositoryStore.saveWidgetKv(widget.id, key, null));
      }
      return true;
    });

    runtime.onMessage('__widget_done', (dynamic args) {
      if (disposed) return null;
      if (args is Map) {
        if (args['ok'] == true) {
          finishOk(args['data']);
        } else {
          finishErr(StateError('${args['error'] ?? '组件执行失败'}'));
        }
      } else {
        finishOk(args);
      }
      return true;
    });

    runtime.onMessage('__widget_async_req', (dynamic args) {
      if (disposed || args is! Map) return false;
      final reqId = args['id'];
      final kind = '${args['kind'] ?? 'http'}';
      unawaited(_handleAsyncRequest(
        dio: dio,
        kind: kind,
        payload: Map<String, dynamic>.from(args),
        cancelToken: cancelToken,
      ).then((resPayload) {
        if (disposed) return;
        runtime.evaluate('globalThis.__resolveWidgetReq($reqId, true, ${jsonEncode(jsonEncode(resPayload))});');
        runtime.executePendingJob();
      }).catchError((Object e) {
        if (disposed) return;
        runtime.evaluate('globalThis.__resolveWidgetReq($reqId, false, ${jsonEncode('$e')});');
        runtime.executePendingJob();
      }));
      return true;
    });

    try {
      runtime.evaluate(WidgetCheerioShim.jsSource);
      runtime.evaluate(_buildRuntimeShim(kvSnapshot: kvMap, dryRun: false));
      final code = normalizeScriptSource(widget.scriptCode);
      final compileRes = runtime.evaluate('''
        var module = { exports: {} };
        var exports = module.exports;
        $code
      ''');
      if (compileRes.isError) {
        throw StateError('组件编译失败: ${compileRes.stringResult}');
      }
      final mergedParams = _mergeModuleDefaults(widget, functionName, params);
      final callRes = runtime.evaluate('''
        (function() {
          var g = typeof globalThis !== 'undefined' ? globalThis : this;
          var fn = g[${jsonEncode(functionName)}] || (module.exports && module.exports[${jsonEncode(functionName)}]);
          if (typeof fn !== 'function') {
            sendMessage('__widget_done', JSON.stringify({ ok: false, error: '未导出函数: ' + ${jsonEncode(functionName)} }));
            return;
          }
          Promise.resolve().then(function() {
            return fn(${jsonEncode(mergedParams)});
          }).then(
            function(out) { sendMessage('__widget_done', JSON.stringify({ ok: true, data: out === undefined ? [] : out })); },
            function(err) { sendMessage('__widget_done', JSON.stringify({ ok: false, error: (err && (err.message || err.stack)) ? String(err.message || err.stack) : String(err) })); }
          );
        })();
      ''');
      if (callRes.isError) {
        throw StateError('组件调用失败: ${callRes.stringResult}');
      }
      runtime.executePendingJob();

      final rawResult = await completer.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () => throw TimeoutException('组件执行超时 (25s)'),
      );
      return normalizeOutputItems(rawResult, widget: widget, tmdbCfg: tmdbCfg);
    } finally {
      disposed = true;
      runtime.dispose();
    }
  }

  static Future<dynamic> _handleAsyncRequest({
    required Dio dio,
    required String kind,
    required Map<String, dynamic> payload,
    CancelToken? cancelToken,
  }) async {
    if (kind == 'tmdb') {
      final endpoint = '${payload['endpoint'] ?? ''}';
      final opts = payload['options'] is Map ? Map<String, dynamic>.from(payload['options']) : const <String, dynamic>{};
      final query = opts['params'] is Map ? Map<String, dynamic>.from(opts['params']) : null;
      return TmdbToolkitService.requestEndpoint(dio, endpoint, query: query, cancelToken: cancelToken);
    }
    final method = '${payload['method'] ?? 'GET'}'.toUpperCase();
    final url = '${payload['url'] ?? ''}'.trim();
    final opts = payload['options'] is Map ? Map<String, dynamic>.from(payload['options']) : const <String, dynamic>{};
    final headers = opts['headers'] is Map ? Map<String, dynamic>.from(opts['headers']) : const <String, dynamic>{};
    final query = opts['params'] is Map ? Map<String, dynamic>.from(opts['params']) : null;
    final resp = await dio.request<dynamic>(
      url,
      data: payload['body'],
      queryParameters: query,
      cancelToken: cancelToken,
      options: Options(
        method: method,
        headers: headers,
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 15),
        validateStatus: (_) => true,
      ),
    );
    dynamic parsedData = resp.data;
    if (parsedData is String) {
      final trimmed = parsedData.trimLeft();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          parsedData = jsonDecode(parsedData);
        } catch (_) {}
      }
    }
    return {
      'data': parsedData,
      'statusCode': resp.statusCode ?? 0,
      'headers': resp.headers.map.map((k, v) => MapEntry(k, v.join(', '))),
    };
  }

  static Map<String, dynamic> _mergeModuleDefaults(
    ForwardWidgetEntry widget,
    String functionName,
    Map<String, dynamic> explicit,
  ) {
    final out = <String, dynamic>{};
    for (final p in widget.globalParams) {
      if (p.value.isNotEmpty) out[p.name] = p.value;
    }
    for (final m in widget.modules) {
      if (m.functionName == functionName) {
        for (final p in m.params) {
          if (p.value.isNotEmpty) out[p.name] = p.value;
        }
        break;
      }
    }
    out.addAll(explicit);
    return out;
  }

  static List<Map<String, dynamic>> normalizeOutputItems(
    dynamic raw, {
    required ForwardWidgetEntry widget,
    TmdbConfig? tmdbCfg,
  }) {
    final list = raw is List
        ? raw
        : (raw is Map && raw['items'] is List
            ? raw['items'] as List
            : (raw is Map && raw['data'] is List ? raw['data'] as List : const []));
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < list.length; i++) {
      final el = list[i];
      if (el is! Map) continue;
      final m = Map<String, dynamic>.from(el);
      final rawPoster = '${m['posterPath'] ?? m['cover'] ?? m['img'] ?? ''}'.trim();
      final rawBackdrop = '${m['backdropPath'] ?? m['backdrop'] ?? ''}'.trim();
      final poster = TmdbToolkitService.resolveImageUrl(rawPoster, size: 'w500', config: tmdbCfg);
      final backdrop = TmdbToolkitService.resolveImageUrl(rawBackdrop, size: 'w780', config: tmdbCfg);
      final mediaType = '${m['mediaType'] ?? 'movie'}';
      final tmdbId = m['tmdbId'] ?? (m['type'] == 'tmdb' ? m['id'] : null);
      final title = '${m['title'] ?? m['name'] ?? '未命名条目'}'.trim();
      final link = '${m['link'] ?? m['url'] ?? (tmdbId != null ? 'tmdb://$mediaType/$tmdbId' : '')}'.trim();
      final year = '${m['releaseDate'] ?? m['year'] ?? ''}'.trim();
      final rating = '${m['rating'] ?? m['voteAverage'] ?? ''}'.trim();
      out.add({
        'id': '${m['id'] ?? 'w_${widget.id}_$i'}',
        'tmdbId': tmdbId,
        'mediaType': mediaType,
        'title': title,
        'cover': poster.isNotEmpty ? poster : backdrop,
        'backdrop': backdrop.isNotEmpty ? backdrop : poster,
        'year': year.length >= 4 ? year.substring(0, 4) : year,
        'rating': rating,
        'badge': rating.isNotEmpty ? '★ $rating' : '${m['genreTitle'] ?? widget.title}',
        'subtitle': '${m['genreTitle'] ?? m['subtitle'] ?? m['subTitle'] ?? ''}',
        'description': '${m['description'] ?? m['overview'] ?? ''}',
        'url': link,
        'sourceId': 'widget:${widget.id}',
        'sourceType': m['type'] == 'tmdb' ? 'tmdb' : 'widget',
      });
    }
    return out;
  }

  static String _buildRuntimeShim({required Map<String, String> kvSnapshot, required bool dryRun}) {
    return '''
(function(global) {
  var _nextId = 1, _pending = {}, _kv = ${jsonEncode(kvSnapshot)};
  global.__resolveWidgetReq = function(id, ok, jsonOrErr) {
    var entry = _pending[id];
    if (!entry) return;
    delete _pending[id];
    if (ok) {
      try { entry.resolve(JSON.parse(jsonOrErr)); } catch (e) { entry.resolve(jsonOrErr); }
    } else {
      entry.reject(new Error(String(jsonOrErr || 'Request failed')));
    }
  };
  function _asyncCall(payload) {
    if ($dryRun) return Promise.resolve({ data: {}, statusCode: 200, headers: {} });
    return new Promise(function(resolve, reject) {
      var id = _nextId++;
      _pending[id] = { resolve: resolve, reject: reject };
      payload.id = id;
      sendMessage('__widget_async_req', JSON.stringify(payload));
    });
  }
  var cheerioApi = global.cheerio || (global.__createWidgetCheerio ? global.__createWidgetCheerio() : { load: function(){ return function(){}; } });
  global.Widget = {
    http: {
      get: function(url, options) { return _asyncCall({ kind: 'http', method: 'GET', url: String(url || ''), options: options || {} }); },
      post: function(url, body, options) { return _asyncCall({ kind: 'http', method: 'POST', url: String(url || ''), body: body, options: options || {} }); }
    },
    html: {
      load: function(html) { return cheerioApi.load(html); }
    },
    tmdb: {
      get: function(endpoint, options) { return _asyncCall({ kind: 'tmdb', endpoint: String(endpoint || ''), options: options || {} }); }
    },
    storage: {
      get: function(k) { var v = _kv[String(k)]; return v === undefined ? null : v; },
      set: function(k, v) { var sk = String(k), sv = String(v == null ? '' : v); _kv[sk] = sv; if (!$dryRun) sendMessage('__widget_storage', JSON.stringify({ op: 'set', key: sk, value: sv })); },
      remove: function(k) { var sk = String(k); delete _kv[sk]; if (!$dryRun) sendMessage('__widget_storage', JSON.stringify({ op: 'remove', key: sk })); }
    }
  };
  if (!global.console) global.console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){} };
  if (typeof global.require !== 'function') {
    global.require = function(name) {
      if (name === 'cheerio') return cheerioApi;
      if (name === 'axios') return global.Widget.http;
      return {};
    };
  }
})(typeof globalThis !== 'undefined' ? globalThis : this);
''';
  }
}
