import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../toolkits/toolkit_models.dart';
import 'audio_script_code_cache.dart';

/// QuickJS 同步泵站与 LX v2 HTTP 传输 / 动作响应解析助手
class AudioScriptHttpPump {
  AudioScriptHttpPump._();

  static const int maxHttpRounds = 12;

  static Future<({Map<String, dynamic>? output, AudioScriptFailureKind failureKind, String? diagnostic})>
      pumpSingleRequest({
    required JavascriptRuntime rt,
    required Dio dio,
    required ToolkitResourceEntry entry,
    required String action,
    required String sourceTag,
    required String songId,
    required String quality,
    required Map<String, dynamic> payload,
    required DateTime deadline,
  }) async {
    rt.evaluate('globalThis.__dcInvokeRequest(${jsonEncode(payload)})');

    var httpRounds = 0;
    while (true) {
      rt.executePendingJob();
      final reqsRaw = rt.evaluate('globalThis.__dcDrainHttp()').stringResult;
      final pending = reqsRaw.startsWith('[')
          ? (jsonDecode(reqsRaw) as List).whereType<Map>().toList()
          : const <Map>[];
      if (pending.isNotEmpty) {
        if (++httpRounds > maxHttpRounds) break;
        final remaining = deadline.difference(DateTime.now());
        if (remaining.isNegative) break;
        final responses = await Future.wait(pending.map((r) => performHttp(dio, r, remaining)));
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
          if (state['error'] != null) {
            final diag = '${entry.title}($sourceTag/$quality): ${state['error']}';
            debugPrint('[AudioScriptSourceRunner] $diag');
            return (output: null, failureKind: AudioScriptFailureKind.sourceError, diagnostic: diag);
          }
          final parsed = parseActionOutput(action, state['result'], entry, quality);
          if (parsed == null) {
            final diag = '${entry.title}($sourceTag/$quality): 返回空或无效结果';
            debugPrint('[AudioScriptSourceRunner] $diag');
            return (output: null, failureKind: AudioScriptFailureKind.trackMiss, diagnostic: diag);
          }
          return (output: parsed, failureKind: AudioScriptFailureKind.none, diagnostic: null);
        }
      }
      if (DateTime.now().isAfter(deadline)) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final diag = '${entry.title}($sourceTag/$quality): 执行超时';
    debugPrint('[AudioScriptSourceRunner] $diag');
    return (output: null, failureKind: AudioScriptFailureKind.sourceError, diagnostic: diag);
  }

  static bool _hasHeaderIgnoreCase(Map<String, dynamic> headers, String target) {
    final lower = target.toLowerCase();
    return headers.keys.any((k) => k.toLowerCase() == lower);
  }

  static Future<({int id, Map<String, dynamic> payload})> performHttp(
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
    dynamic requestData = req['body'];
    final bodyB64 = '${req['bodyB64'] ?? ''}'.trim();
    if (requestData == null && bodyB64.isNotEmpty) {
      requestData = base64Decode(bodyB64);
    } else if (requestData == null && req['json'] != null && req['json'] != true && req['json'] != false) {
      requestData = jsonEncode(req['json']);
      if (!_hasHeaderIgnoreCase(headers, 'content-type')) headers['Content-Type'] = Headers.jsonContentType;
    } else if (requestData is Map || requestData is List) {
      requestData = jsonEncode(requestData);
      if (!_hasHeaderIgnoreCase(headers, 'content-type')) headers['Content-Type'] = Headers.jsonContentType;
    } else if (requestData == null && req['formData'] is Map) {
      requestData = FormData.fromMap(Map<String, dynamic>.from(req['formData'] as Map));
    } else if (requestData == null && req['form'] is Map) {
      requestData = Map<String, dynamic>.from(req['form'] as Map);
      if (!_hasHeaderIgnoreCase(headers, 'content-type')) headers['Content-Type'] = Headers.formUrlEncodedContentType;
    }
    final reqTimeoutMs = int.tryParse('${req['timeout'] ?? 0}') ?? 0;
    final effectiveTimeout = (reqTimeoutMs > 0 && reqTimeoutMs < timeout.inMilliseconds)
        ? Duration(milliseconds: reqTimeoutMs)
        : timeout;
    final wantsBytes = '${req['responseType'] ?? ''}'.toLowerCase() == 'buffer';
    try {
      final resp = await dio
          .request<List<int>>(
            url,
            data: requestData,
            options: Options(method: method, headers: headers, responseType: ResponseType.bytes, validateStatus: (_) => true),
          )
          .timeout(effectiveTimeout);
      final rawBytes = resp.data ?? const <int>[];
      final bodyText = utf8.decode(rawBytes, allowMalformed: true);
      dynamic parsedBody = bodyText;
      try {
        if (bodyText.trimLeft().startsWith('{') || bodyText.trimLeft().startsWith('[')) {
          parsedBody = jsonDecode(bodyText);
        }
      } catch (_) {}
      final lowerHeaders = resp.headers.map.map((k, v) => MapEntry(k.toLowerCase(), v.join(', ')));
      return (
        id: id,
        payload: {
          'statusCode': resp.statusCode ?? 200,
          'statusMessage': resp.statusMessage ?? '',
          'headers': lowerHeaders,
          'body': parsedBody,
          'raw': bodyText,
          'rawBody': bodyText,
          if (wantsBytes) 'bytesB64': base64Encode(rawBytes),
        }
      );
    } catch (e) {
      return (id: id, payload: {'error': '$e', 'statusCode': 0, 'body': ''});
    }
  }

  static Map<String, dynamic>? parseActionOutput(
    String action,
    dynamic rawOut,
    ToolkitResourceEntry entry,
    String quality,
  ) {
    if (action == 'lyric') {
      final map = rawOut is String ? {'lyric': rawOut} : (rawOut is Map ? Map<String, dynamic>.from(rawOut) : null);
      if (map == null || '${map['lyric'] ?? ''}'.trim().isEmpty) return null;
      return {
        'lyric': '${map['lyric'] ?? ''}',
        if (map['tlyric'] != null) 'tlyric': '${map['tlyric']}',
        if (map['rlyric'] != null) 'rlyric': '${map['rlyric']}',
        'sourceId': entry.id,
        'sourceTitle': entry.title,
      };
    }
    final map = rawOut is String ? {'url': rawOut} : (rawOut is Map ? Map<String, dynamic>.from(rawOut) : null);
    if (map == null) return null;
    final url = '${map['url'] ?? ''}'.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
    return {
      'url': url,
      if (action == 'musicUrl') 'quality': '${map['quality'] ?? quality}',
      'sourceId': entry.id,
      'sourceTitle': entry.title,
      if (map['headers'] is Map) 'headers': Map<String, dynamic>.from(map['headers'] as Map),
    };
  }
}
