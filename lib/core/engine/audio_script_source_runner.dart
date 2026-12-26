import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../toolkits/toolkit_models.dart';
import '../kernel/negotiation_trace.dart';
import 'lx_script_crypto_bridge.dart';
import 'lx_script_prelude.dart';

/// 隔离 JS 沙箱音频自定义脚本执行器（完整兼容 LX Music v2 协议，零内置商业脚本或域名）
///
/// 采用同步 QuickJS 泵站队列模型（零 async onMessage FFI 悬空指针风险），
/// 所有网络请求经由受控 `Dio` 通道并发执行并带总超时熔断。
class AudioScriptSourceRunner {
  AudioScriptSourceRunner._();

  static const Duration defaultTimeout = Duration(seconds: 6);

  static String? lastDiagnostic;
  static String? lastResolvedSummary;

  static const Duration urlCacheTtl = Duration(minutes: 15);
  static const int _maxUrlCacheEntries = 128;
  static final Map<String, ({Map<String, dynamic> data, int expiresAtMs})> _urlCache = {};

  static void clearUrlCache() => _urlCache.clear();

  /// 按源 ID 精确失效内存直链缓存（删源/停用/取消授权时级联调用）
  static int invalidateBySourceId(String sourceId) {
    final prefix = '${sourceId.trim()}|';
    if (prefix == '|') return 0;
    final keys = _urlCache.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      _urlCache.remove(k);
    }
    return keys.length;
  }

  /// 仅用于测试验证缓存命中与失效
  static int get urlCacheLength => _urlCache.length;

  static String _buildCacheKey(String entryId, String sourceTag, String songId, String quality) =>
      '$entryId|$sourceTag|$songId|$quality';

  static String normalizeQuality(String raw) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) return '320k';
    if (q == '128' || q == '128k' || q == '128kmp3' || q.startsWith('128k')) return '128k';
    if (q == '320' || q == '320k' || q == '320kmp3' || q.startsWith('320k')) return '320k';
    if (q == 'flac24bit' || q == 'hires' || q == 'hr' || q.contains('24bit')) return 'flac24bit';
    if (q == 'flac' || q == 'sq' || q == '2000kflac' || q.contains('flac')) return 'flac';
    return q;
  }

  /// 智能推断歌曲平台标识（避免网易云歌单/榜单 ID 被误标为 kw）
  static String inferSourceTag(Map<String, dynamic> params) {
    final explicit = '${params['sourceTag'] ?? params['source'] ?? ''}'.trim().toLowerCase();
    if (explicit.isNotEmpty) return explicit;
    if ('${params['kwRid'] ?? ''}'.trim().isNotEmpty) return 'kw';
    if ('${params['hash'] ?? ''}'.trim().isNotEmpty) return 'kg';
    if ('${params['songmid'] ?? ''}'.trim().isNotEmpty) return 'tx';
    return 'wy';
  }

  /// 执行 `inited` 能力握手，返回脚本上报的平台清单、动作与音质
  static Future<Map<String, dynamic>> probeScript(
    ToolkitResourceEntry entry,
    Dio dio, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final code = await _loadScriptCode(entry, dio);
    if (code.trim().isEmpty) {
      return {'ok': false, 'note': '缺少脚本内容', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
    }
    final rt = getJavascriptRuntime();
    try {
      LxScriptCryptoBridge.register(rt);
      rt.evaluate(buildLxScriptPrelude(
        scriptName: entry.title,
        scriptVersion: '1.0.0',
        rawCode: code,
        invokeHandler: false,
      ));
      final deadline = DateTime.now().add(timeout);
      for (var i = 0; i < 6; i++) {
        rt.executePendingJob();
        final initedRaw = rt.evaluate('globalThis.__dcReadInited()').stringResult;
        if (initedRaw.startsWith('{')) {
          final inited = jsonDecode(initedRaw) as Map<String, dynamic>;
          if (inited['called'] == true) {
            final sources = inited['sources'] is Map ? Map<String, dynamic>.from(inited['sources'] as Map) : const <String, dynamic>{};
            final platforms = sources.keys.toList();
            final actions = <String>{};
            final qualities = <String>{};
            for (final v in sources.values.whereType<Map>()) {
              if (v['actions'] is List) {
                for (final a in v['actions'] as List) {
                  final s = '$a'.trim();
                  if (s.isNotEmpty) actions.add(s);
                }
              }
              if (v['qualitys'] is List) {
                for (final q in v['qualitys'] as List) {
                  final s = '$q'.trim();
                  if (s.isNotEmpty) qualities.add(s);
                }
              }
            }
            return {
              'ok': true,
              'platforms': platforms,
              'actions': actions.toList(),
              'qualities': qualities.toList(),
              'sources': sources,
              'note': platforms.isNotEmpty ? '就绪 · ${platforms.join(',')}' : '已初始化',
            };
          }
        }
        final stateRaw = rt.evaluate('globalThis.__dcReadState()').stringResult;
        if (stateRaw.startsWith('{')) {
          final st = jsonDecode(stateRaw) as Map<String, dynamic>;
          if (st['error'] != null) {
            return {'ok': false, 'note': '初始化异常: ${st['error']}', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
          }
        }
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
      return {'ok': true, 'platforms': const <String>[], 'sources': const <String, dynamic>{}, 'note': '音频脚本就绪'};
    } catch (e) {
      return {'ok': false, 'note': '脚本加载失败: $e', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
    } finally {
      rt.dispose();
    }
  }

  static const List<String> qualityFallbackChain = ['flac24bit', 'flac', '320k', '128k'];

  /// 根据目标音质（含 auto）与脚本声明的音质集合生成自动降级尝试序列
  static List<String> buildQualityChain(String requestedRaw, {List<String> supportedQualities = const []}) {
    final normReq = requestedRaw.trim().toLowerCase();
    final isAuto = normReq.isEmpty || normReq == 'auto';
    final start = isAuto ? 'flac24bit' : normalizeQuality(normReq);
    final idx = qualityFallbackChain.indexOf(start);
    final base = idx >= 0
        ? qualityFallbackChain.sublist(idx)
        : <String>[start, ...qualityFallbackChain.where((q) => q != start)];
    if (supportedQualities.isEmpty) return base;
    final sup = supportedQualities.map((e) => normalizeQuality(e)).toSet();
    final filtered = base.where(sup.contains).toList();
    return filtered.isNotEmpty ? filtered : base;
  }

  static Future<Map<String, dynamic>?> resolveAudio(
    ToolkitResourceEntry entry,
    Map<String, dynamic> params,
    Dio dio, {
    Duration timeout = defaultTimeout,
    bool bypassCache = false,
  }) async {
    final sourceTag = inferSourceTag(params);
    final songId = sourceTag == 'kw' && '${params['kwRid'] ?? ''}'.trim().isNotEmpty
        ? '${params['kwRid']}'.trim()
        : '${params['songId'] ?? params['id'] ?? params['kwRid'] ?? ''}'.trim();
    final chain = buildQualityChain(
      '${params['quality'] ?? 'auto'}',
      supportedQualities: entry.supportedQualities,
    );
    final sw = Stopwatch()..start();
    if (!bypassCache && songId.isNotEmpty) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final q in chain) {
        final key = _buildCacheKey(entry.id, sourceTag, songId, q);
        final hit = _urlCache[key];
        if (hit != null) {
          if (hit.expiresAtMs > nowMs) {
            sw.stop();
            final trace = NegotiationTrace(
              role: 'audio-resolver',
              providerId: entry.id,
              providerTitle: entry.title,
              variantLabel: q,
              fromCache: true,
              latencyMs: sw.elapsedMilliseconds,
            );
            lastResolvedSummary = trace.summary;
            lastDiagnostic = null;
            return {
              ...Map<String, dynamic>.from(hit.data),
              'trace': trace.toJson(),
              'sourceSummary': trace.summary,
            };
          }
          _urlCache.remove(key);
        }
      }
    }
    final deadline = DateTime.now().add(timeout);
    for (var i = 0; i < chain.length; i++) {
      final q = chain[i];
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= const Duration(milliseconds: 250)) break;
      final out = await resolveAction(
        entry,
        'musicUrl',
        {...params, 'quality': q},
        dio,
        timeout: remaining,
      );
      if (out != null && '${out['url'] ?? ''}'.isNotEmpty) {
        sw.stop();
        final resolvedQ = '${out['quality'] ?? q}';
        final trace = NegotiationTrace(
          role: 'audio-resolver',
          providerId: entry.id,
          providerTitle: entry.title,
          variantLabel: resolvedQ,
          fallbackUsed: i > 0,
          latencyMs: sw.elapsedMilliseconds,
        );
        if (songId.isNotEmpty) {
          final key = _buildCacheKey(entry.id, sourceTag, songId, resolvedQ);
          if (_urlCache.length >= _maxUrlCacheEntries) {
            _urlCache.remove(_urlCache.keys.first);
          }
          _urlCache[key] = (
            data: Map<String, dynamic>.from(out),
            expiresAtMs: DateTime.now().millisecondsSinceEpoch + urlCacheTtl.inMilliseconds,
          );
        }
        lastResolvedSummary = trace.summary;
        final resolvedHost = Uri.tryParse('${out['url'] ?? ''}')?.host ?? '';
        debugPrint('[AudioScriptSourceRunner] ${trace.summary} -> host=$resolvedHost');
        return {
          ...out,
          'trace': trace.toJson(),
          'sourceSummary': trace.summary,
        };
      }
    }
    return null;
  }

  /// 分发 LX v2 标准动作：`musicUrl` / `lyric` / `pic`
  static Future<Map<String, dynamic>?> resolveAction(
    ToolkitResourceEntry entry,
    String action,
    Map<String, dynamic> params,
    Dio dio, {
    Duration timeout = defaultTimeout,
  }) async {
    final code = await _loadScriptCode(entry, dio);
    if (code.trim().isEmpty) return null;

    final rt = getJavascriptRuntime();
    try {
      LxScriptCryptoBridge.register(rt);
      final sourceTag = inferSourceTag(params);
      final quality = normalizeQuality('${params['quality'] ?? '320k'}');
      final rawSongId = '${params['songId'] ?? params['id'] ?? params['kwRid'] ?? ''}'.trim();
      final songId = sourceTag == 'kw' && '${params['kwRid'] ?? ''}'.trim().isNotEmpty
          ? '${params['kwRid']}'.trim()
          : rawSongId;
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
        'action': action,
        'info': action == 'musicUrl' ? {'type': quality, 'musicInfo': musicInfo} : {'musicInfo': musicInfo},
      });

      rt.evaluate(buildLxScriptPrelude(
        scriptName: entry.title,
        scriptVersion: '1.0.0',
        rawCode: code,
        payloadJson: payloadJson,
        invokeHandler: true,
      ));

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
            if (state['error'] != null) {
              lastDiagnostic = '${entry.title}($sourceTag/$quality): ${state['error']}';
              debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
              return null;
            }
            final parsed = _parseActionOutput(action, state['result'], entry, quality);
            if (parsed == null) {
              lastDiagnostic = '${entry.title}($sourceTag/$quality): 返回空或无效直链';
              debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
            } else {
              lastDiagnostic = null;
            }
            return parsed;
          }
        }
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
      lastDiagnostic = '${entry.title}($sourceTag/$quality): 执行超时';
      debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
      return null;
    } catch (e) {
      lastDiagnostic = '${entry.title}: 沙箱异常 $e';
      debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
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
    dynamic requestData = req['body'];
    if (requestData == null && req['json'] != null && req['json'] != true && req['json'] != false) {
      requestData = jsonEncode(req['json']);
      headers.putIfAbsent('Content-Type', () => Headers.jsonContentType);
    } else if (requestData is Map || requestData is List) {
      requestData = jsonEncode(requestData);
      headers.putIfAbsent('Content-Type', () => Headers.jsonContentType);
    } else if (requestData == null && req['formData'] is Map) {
      requestData = FormData.fromMap(Map<String, dynamic>.from(req['formData'] as Map));
    } else if (requestData == null && req['form'] is Map) {
      requestData = Map<String, dynamic>.from(req['form'] as Map);
      headers.putIfAbsent('Content-Type', () => Headers.formUrlEncodedContentType);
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

  static Map<String, dynamic>? _parseActionOutput(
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
