import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_js/flutter_js.dart';
import '../toolkits/toolkit_models.dart';

/// 隔离 JS 沙箱音频自定义脚本执行器（严格中立，不预置任何商业脚本或域名）
///
/// 采用同步 QuickJS 泵站队列模型（零 async onMessage FFI 悬空指针风险），
/// 所有网络请求经由受控 `Dio` 通道并发执行并带总超时熔断。
class AudioScriptSourceRunner {
  AudioScriptSourceRunner._();

  static const Duration defaultTimeout = Duration(seconds: 5);

  static Future<Map<String, dynamic>?> resolveAudio(
    ToolkitResourceEntry entry,
    Map<String, dynamic> params,
    Dio dio, {
    Duration timeout = defaultTimeout,
  }) async {
    final code = await _loadScriptCode(entry, dio);
    if (code.trim().isEmpty) return null;

    final rt = getJavascriptRuntime();
    try {
      rt.onMessage('audioMd5', (dynamic args) {
        return md5.convert(utf8.encode('${args ?? ''}')).toString();
      });

      final sourceTag = '${params['sourceTag'] ?? params['source'] ?? 'kw'}'.trim().toLowerCase();
      final quality = '${params['quality'] ?? '320k'}'.trim();
      final songId = '${params['songId'] ?? params['id'] ?? params['kwRid'] ?? ''}'.trim();
      final musicInfo = {
        'songmid': songId,
        'hash': songId,
        'copyrightId': songId,
        'rid': songId,
        'id': songId,
        'name': '${params['title'] ?? params['name'] ?? ''}'.trim(),
        'singer': '${params['artist'] ?? params['singer'] ?? ''}'.trim(),
        'albumName': '${params['album'] ?? ''}'.trim(),
        'source': sourceTag,
      };
      final payloadJson = jsonEncode({
        'source': sourceTag,
        'action': 'musicUrl',
        'info': {'type': quality, 'musicInfo': musicInfo},
      });
      final safeCode = jsonEncode(code);

      rt.evaluate('''
        (function() {
          var global = typeof globalThis !== 'undefined' ? globalThis : this;
          var _handlers = {};
          var _pendingReqs = [];
          var _callbacks = {};
          var _nextReqId = 1;
          var _state = { done: false, result: null, error: null };
          var EVENT_NAMES = { request: 'request', inited: 'inited', updateAlert: 'updateAlert' };
          var lx = {
            version: '2.0.0',
            env: 'desktop',
            EVENT_NAMES: EVENT_NAMES,
            currentScriptInfo: { name: ${jsonEncode(entry.title)}, version: '1.0.0' },
            on: function(evt, fn) { _handlers[evt] = fn; },
            send: function() { return Promise.resolve(); },
            request: function(url, options, callback) {
              var id = _nextReqId++;
              var opt = options || {};
              _callbacks[id] = callback;
              _pendingReqs.push({
                id: id,
                url: String(url || ''),
                method: opt.method || 'GET',
                headers: opt.headers || {},
                body: opt.body,
                form: opt.form
              });
              return function() { delete _callbacks[id]; };
            },
            utils: {
              crypto: {
                md5: function(str) { return String(sendMessage('audioMd5', String(str || '')) || ''); },
                randomBytes: function(n) { return new Uint8Array(Number(n || 16)); }
              }
            }
          };
          global.lx = lx;
          global.__dcDrainHttp = function() {
            var copy = _pendingReqs.slice();
            _pendingReqs.length = 0;
            return JSON.stringify(copy);
          };
          global.__dcDeliverHttp = function(id, resObj) {
            var cb = _callbacks[id];
            delete _callbacks[id];
            if (typeof cb === 'function') {
              var err = resObj && resObj.error ? new Error(resObj.error) : null;
              cb(err, resObj, resObj ? resObj.body : '');
            }
          };
          global.__dcReadState = function() { return JSON.stringify(_state); };

          var module = { exports: {} };
          var exports = module.exports;
          var fn = new Function('lx', 'module', 'exports', $safeCode);
          fn(lx, module, exports);
          var handler = _handlers['request'] || (module.exports && (module.exports.resolveAudio || module.exports.musicUrl));
          if (typeof handler !== 'function') {
            _state.done = true;
            return;
          }
          Promise.resolve(handler($payloadJson)).then(function(out) {
            _state.done = true;
            _state.result = out;
          }).catch(function(err) {
            _state.done = true;
            _state.error = String(err);
          });
        })();
      ''');

      final deadline = DateTime.now().add(timeout);
      for (var hop = 0; hop < 8; hop++) {
        rt.executePendingJob();
        final reqsRaw = rt.evaluate('globalThis.__dcDrainHttp()').stringResult;
        final pending = reqsRaw.startsWith('[') ? (jsonDecode(reqsRaw) as List).whereType<Map>().toList() : const <Map>[];
        if (pending.isNotEmpty) {
          final remaining = deadline.difference(DateTime.now());
          if (remaining.isNegative) break;
          final responses = await Future.wait(pending.map((r) => _performHttp(dio, r, remaining)));
          for (final item in responses) {
            rt.evaluate('globalThis.__dcDeliverHttp(${item.id}, ${jsonEncode(item.payload)})');
          }
          rt.executePendingJob();
          continue;
        }
        final stateRaw = rt.evaluate('globalThis.__dcReadState()').stringResult;
        if (stateRaw.startsWith('{')) {
          final state = jsonDecode(stateRaw) as Map<String, dynamic>;
          if (state['done'] == true) {
            return _parseOutput(state['result'], entry, quality);
          }
        }
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      rt.dispose();
    }
  }

  static Future<({int id, Map<String, dynamic> payload})> _performHttp(
    Dio dio,
    Map req,
    Duration timeout,
  ) async {
    final id = int.tryParse('${req['id'] ?? 0}') ?? 0;
    final url = '${req['url'] ?? ''}'.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return (id: id, payload: {'error': 'INVALID_URL', 'statusCode': 0, 'body': ''});
    }
    final method = '${req['method'] ?? 'GET'}'.toUpperCase();
    final headers = req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : <String, dynamic>{};
    try {
      final resp = await dio
          .request<String>(
            url,
            data: req['body'] ?? req['form'] ?? req['data'],
            options: Options(method: method, headers: headers, responseType: ResponseType.plain, validateStatus: (_) => true),
          )
          .timeout(timeout);
      final bodyText = resp.data ?? '';
      dynamic parsedBody = bodyText;
      try {
        if (bodyText.trimLeft().startsWith('{') || bodyText.trimLeft().startsWith('[')) {
          parsedBody = jsonDecode(bodyText);
        }
      } catch (_) {}
      return (
        id: id,
        payload: {
          'statusCode': resp.statusCode ?? 200,
          'headers': resp.headers.map.map((k, v) => MapEntry(k, v.join(', '))),
          'body': parsedBody,
          'rawBody': bodyText,
        }
      );
    } catch (e) {
      return (id: id, payload: {'error': '$e', 'statusCode': 0, 'body': ''});
    }
  }

  static Map<String, dynamic>? _parseOutput(dynamic rawOut, ToolkitResourceEntry entry, String quality) {
    final map = rawOut is String ? {'url': rawOut} : (rawOut is Map ? Map<String, dynamic>.from(rawOut) : null);
    if (map == null) return null;
    final url = '${map['url'] ?? ''}'.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
    return {
      'url': url,
      'quality': '${map['quality'] ?? quality}',
      'sourceId': entry.id,
      'sourceTitle': entry.title,
      if (map['headers'] is Map) 'headers': Map<String, dynamic>.from(map['headers'] as Map),
    };
  }

  static Future<String> _loadScriptCode(ToolkitResourceEntry entry, Dio dio) async {
    if (entry.scriptCode.trim().isNotEmpty) return entry.scriptCode;
    final url = entry.baseUrl.trim();
    if (url.startsWith('http://') || url.startsWith('https://')) {
      try {
        final resp = await dio
            .get<String>(url, options: Options(responseType: ResponseType.plain, validateStatus: (_) => true))
            .timeout(defaultTimeout);
        if (resp.statusCode == 200 && (resp.data?.isNotEmpty ?? false)) return resp.data!;
      } catch (_) {}
    }
    return '';
  }
}
