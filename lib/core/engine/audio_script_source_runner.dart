import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../kernel/negotiation_trace.dart';
import '../toolkits/toolkit_models.dart';
import 'audio_script_code_cache.dart';
import 'audio_script_http_pump.dart';
import 'lx_script_crypto_bridge.dart';
import 'lx_script_prelude.dart';

export 'audio_script_code_cache.dart' show AudioScriptFailureKind, AudioPlatformTarget;

/// 隔离 JS 沙箱音频自定义脚本执行器（完整兼容 LX Music v2 协议，零内置商业脚本或域名）
///
/// 采用同步 QuickJS 泵站队列模型（零 async onMessage FFI 悬空指针风险），
/// 单次解析复用单一运行时并按 `inited.sources[sourceTag]` 精确裁剪动作与音质降级链。
class AudioScriptSourceRunner {
  AudioScriptSourceRunner._();

  static const Duration defaultTimeout = Duration(seconds: 6);
  static const Duration urlCacheTtl = Duration(minutes: 15);
  static const int _maxUrlCacheEntries = 128;
  static const List<String> qualityFallbackChain = ['flac24bit', 'flac', '320k', '128k'];

  static String? lastDiagnostic;
  static String? lastResolvedSummary;
  static AudioScriptFailureKind lastFailureKind = AudioScriptFailureKind.none;
  static final Map<String, ({Map<String, dynamic> data, int expiresAtMs})> _urlCache = {};

  static void clearUrlCache() {
    _urlCache.clear();
    AudioScriptCodeCache.clear();
  }

  /// 按源 ID 精确失效内存直链缓存与远程脚本缓存（删源/停用/取消授权时级联调用）
  static int invalidateBySourceId(String sourceId) {
    AudioScriptCodeCache.invalidateBySourceId(sourceId);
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
    if ('${params['copyrightId'] ?? ''}'.trim().isNotEmpty) return 'mg';
    return 'wy';
  }

  static List<AudioPlatformTarget> buildCandidateTargets(Map<String, dynamic> params) =>
      AudioScriptCodeCache.buildCandidateTargets(params, inferPrimaryTag: inferSourceTag);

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
    final sup = supportedQualities.map(normalizeQuality).toSet();
    final filtered = base.where(sup.contains).toList();
    return filtered.isNotEmpty ? filtered : base;
  }

  static Future<Map<String, dynamic>?> _waitForInited(JavascriptRuntime rt, Duration maxWait) async {
    final deadline = DateTime.now().add(maxWait);
    for (var i = 0; i < 12; i++) {
      rt.executePendingJob();
      final initedRaw = rt.evaluate('globalThis.__dcReadInited()').stringResult;
      if (initedRaw.startsWith('{')) {
        final inited = jsonDecode(initedRaw) as Map<String, dynamic>;
        if (inited['called'] == true) {
          return inited['sources'] is Map
              ? Map<String, dynamic>.from(inited['sources'] as Map)
              : const <String, dynamic>{};
        }
      }
      final stateRaw = rt.evaluate('globalThis.__dcReadState()').stringResult;
      if (stateRaw.startsWith('{') && (jsonDecode(stateRaw) as Map)['error'] != null) return null;
      if (DateTime.now().isAfter(deadline)) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return null;
  }

  static Map<String, dynamic> _parseInitedSources(JavascriptRuntime rt) {
    final raw = rt.evaluate('globalThis.__dcReadInited()').stringResult;
    if (!raw.startsWith('{')) return const {};
    final inited = jsonDecode(raw);
    return (inited is Map && inited['called'] == true && inited['sources'] is Map)
        ? Map<String, dynamic>.from(inited['sources'] as Map)
        : const {};
  }

  static String? _readInitError(JavascriptRuntime rt) {
    final stateRaw = rt.evaluate('globalThis.__dcReadState()').stringResult;
    if (!stateRaw.startsWith('{')) return null;
    final err = (jsonDecode(stateRaw) as Map<String, dynamic>)['error'];
    return err?.toString();
  }

  /// 执行 `inited` 能力握手，返回脚本上报的平台清单、动作与音质
  static Future<Map<String, dynamic>> probeScript(
    ToolkitResourceEntry entry,
    Dio dio, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final code = await AudioScriptCodeCache.loadScriptCode(entry, dio);
    if (code.trim().isEmpty) {
      return {'ok': false, 'note': '缺少脚本内容', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
    }
    final rt = getJavascriptRuntime();
    try {
      LxScriptCryptoBridge.register(rt);
      rt.evaluate(buildLxScriptPrelude(scriptName: entry.title, scriptVersion: '1.0.0', rawCode: code, invokeHandler: false));
      final sources = await _waitForInited(rt, timeout);
      if (sources != null) {
        final platforms = sources.keys.toList();
        final actions = <String>{};
        final qualities = <String>{};
        for (final v in sources.values.whereType<Map>()) {
          if (v['actions'] is List) {
            actions.addAll((v['actions'] as List).map((a) => '$a'.trim()).where((s) => s.isNotEmpty));
          }
          if (v['qualitys'] is List) {
            qualities.addAll((v['qualitys'] as List).map((q) => '$q'.trim()).where((s) => s.isNotEmpty));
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
      final initErr = _readInitError(rt);
      if (initErr != null) {
        return {'ok': false, 'note': '初始化异常: $initErr', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
      }
      return {'ok': true, 'platforms': const <String>[], 'sources': const <String, dynamic>{}, 'note': '音频脚本就绪'};
    } catch (e) {
      return {'ok': false, 'note': '脚本加载失败: $e', 'platforms': const <String>[], 'sources': const <String, dynamic>{}};
    } finally {
      rt.dispose();
    }
  }

  static Map<String, dynamic> _buildPayload(
    String action,
    String sourceTag,
    String songId,
    String quality,
    Map<String, dynamic> params,
  ) {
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
    return {
      'source': sourceTag,
      'action': action,
      'info': action == 'musicUrl' ? {'type': quality, 'musicInfo': musicInfo} : {'musicInfo': musicInfo},
    };
  }

  static Map<String, dynamic>? _lookupUrlCache(
    ToolkitResourceEntry entry,
    List<AudioPlatformTarget> targets,
    String requestedQuality,
    Stopwatch sw,
  ) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final target in targets) {
      final chain = buildQualityChain(requestedQuality, supportedQualities: entry.supportedQualities);
      for (final q in chain) {
        final key = _buildCacheKey(entry.id, target.sourceTag, target.songId, q);
        final hit = _urlCache[key];
        if (hit == null) continue;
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
          lastFailureKind = AudioScriptFailureKind.none;
          return {...Map<String, dynamic>.from(hit.data), 'trace': trace.toJson(), 'sourceSummary': trace.summary};
        }
        _urlCache.remove(key);
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>?> resolveAudio(
    ToolkitResourceEntry entry,
    Map<String, dynamic> params,
    Dio dio, {
    Duration timeout = defaultTimeout,
    bool bypassCache = false,
  }) async {
    final targets = buildCandidateTargets(params);
    if (targets.isEmpty) {
      lastFailureKind = AudioScriptFailureKind.trackMiss;
      lastDiagnostic = '${entry.title}: 缺少歌曲标识';
      return null;
    }
    final requestedQuality = '${params['quality'] ?? 'auto'}';
    final sw = Stopwatch()..start();
    if (!bypassCache) {
      final cached = _lookupUrlCache(entry, targets, requestedQuality, sw);
      if (cached != null) return cached;
    }

    final code = await AudioScriptCodeCache.loadScriptCode(entry, dio);
    if (code.trim().isEmpty) {
      lastFailureKind = AudioScriptFailureKind.sourceError;
      lastDiagnostic = '${entry.title}: 缺少脚本内容或加载失败';
      return null;
    }

    final rt = getJavascriptRuntime();
    try {
      LxScriptCryptoBridge.register(rt);
      rt.evaluate(buildLxScriptPrelude(scriptName: entry.title, scriptVersion: '1.0.0', rawCode: code, invokeHandler: false));
      final initedSources = await _waitForInited(rt, const Duration(milliseconds: 120)) ?? _parseInitedSources(rt);
      final initErr = _readInitError(rt);
      if (initErr != null) {
        lastFailureKind = AudioScriptFailureKind.sourceError;
        lastDiagnostic = '${entry.title}: 初始化异常 $initErr';
        return null;
      }

      final deadline = DateTime.now().add(timeout);
      var anySupported = false;
      var hadSourceError = false;
      var attempts = 0;

      for (final target in targets) {
        if (!AudioScriptCodeCache.supportsTargetInSources(initedSources, target.sourceTag, 'musicUrl')) continue;
        anySupported = true;
        final platformQualities = AudioScriptCodeCache.platformQualitiesOf(
          initedSources, target.sourceTag, entry.supportedQualities,
        );
        for (final q in buildQualityChain(requestedQuality, supportedQualities: platformQualities)) {
          if (deadline.difference(DateTime.now()) <= const Duration(milliseconds: 150)) {
            hadSourceError = true;
            break;
          }
          final res = await AudioScriptHttpPump.pumpSingleRequest(
            rt: rt, dio: dio, entry: entry, action: 'musicUrl',
            sourceTag: target.sourceTag, songId: target.songId, quality: q,
            payload: _buildPayload('musicUrl', target.sourceTag, target.songId, q, params),
            deadline: deadline,
          );
          if (res.diagnostic != null) lastDiagnostic = res.diagnostic;
          if (res.output != null) {
            sw.stop();
            final resolvedQ = '${res.output!['quality'] ?? q}';
            final trace = NegotiationTrace(
              role: 'audio-resolver', providerId: entry.id, providerTitle: entry.title,
              variantLabel: resolvedQ, fallbackUsed: attempts > 0, latencyMs: sw.elapsedMilliseconds,
            );
            if (_urlCache.length >= _maxUrlCacheEntries) _urlCache.remove(_urlCache.keys.first);
            _urlCache[_buildCacheKey(entry.id, target.sourceTag, target.songId, resolvedQ)] = (
              data: Map<String, dynamic>.from(res.output!),
              expiresAtMs: DateTime.now().millisecondsSinceEpoch + urlCacheTtl.inMilliseconds,
            );
            lastResolvedSummary = trace.summary;
            lastDiagnostic = null;
            lastFailureKind = AudioScriptFailureKind.none;
            debugPrint('[AudioScriptSourceRunner] ${trace.summary} (${target.sourceTag}) -> host=${Uri.tryParse('${res.output!['url'] ?? ''}')?.host ?? ''}');
            return {...res.output!, 'trace': trace.toJson(), 'sourceSummary': trace.summary};
          }
          attempts++;
          if (res.failureKind == AudioScriptFailureKind.sourceError) hadSourceError = true;
        }
      }

      lastFailureKind = !anySupported
          ? AudioScriptFailureKind.unsupportedPlatform
          : (hadSourceError ? AudioScriptFailureKind.sourceError : AudioScriptFailureKind.trackMiss);
      if (!anySupported) lastDiagnostic = '${entry.title}: 不支持当前歌曲平台';
      return null;
    } catch (e) {
      lastFailureKind = AudioScriptFailureKind.sourceError;
      lastDiagnostic = '${entry.title}: 沙箱异常 $e';
      debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
      return null;
    } finally {
      rt.dispose();
    }
  }

  /// 分发 LX v2 标准动作：`musicUrl` / `lyric` / `pic`
  static Future<Map<String, dynamic>?> resolveAction(
    ToolkitResourceEntry entry,
    String action,
    Map<String, dynamic> params,
    Dio dio, {
    Duration timeout = defaultTimeout,
  }) async {
    final code = await AudioScriptCodeCache.loadScriptCode(entry, dio);
    if (code.trim().isEmpty) {
      lastFailureKind = AudioScriptFailureKind.sourceError;
      lastDiagnostic = '${entry.title}: 缺少脚本内容或加载失败';
      return null;
    }
    final targets = buildCandidateTargets(params);
    if (targets.isEmpty) {
      lastFailureKind = AudioScriptFailureKind.trackMiss;
      return null;
    }
    final quality = normalizeQuality('${params['quality'] ?? '320k'}');
    final rt = getJavascriptRuntime();
    try {
      LxScriptCryptoBridge.register(rt);
      rt.evaluate(buildLxScriptPrelude(scriptName: entry.title, scriptVersion: '1.0.0', rawCode: code, invokeHandler: false));
      final initedSources = await _waitForInited(rt, const Duration(milliseconds: 120)) ?? _parseInitedSources(rt);
      final deadline = DateTime.now().add(timeout);
      var anySupported = false;
      var hadSourceError = false;
      for (final target in targets) {
        if (!AudioScriptCodeCache.supportsTargetInSources(initedSources, target.sourceTag, action)) continue;
        anySupported = true;
        final res = await AudioScriptHttpPump.pumpSingleRequest(
          rt: rt, dio: dio, entry: entry, action: action,
          sourceTag: target.sourceTag, songId: target.songId, quality: quality,
          payload: _buildPayload(action, target.sourceTag, target.songId, quality, params),
          deadline: deadline,
        );
        if (res.diagnostic != null) lastDiagnostic = res.diagnostic;
        if (res.output != null) {
          lastFailureKind = AudioScriptFailureKind.none;
          lastDiagnostic = null;
          return res.output;
        }
        if (res.failureKind == AudioScriptFailureKind.sourceError) hadSourceError = true;
      }
      lastFailureKind = !anySupported
          ? AudioScriptFailureKind.unsupportedPlatform
          : (hadSourceError ? AudioScriptFailureKind.sourceError : AudioScriptFailureKind.trackMiss);
      return null;
    } catch (e) {
      lastFailureKind = AudioScriptFailureKind.sourceError;
      lastDiagnostic = '${entry.title}: 沙箱异常 $e';
      debugPrint('[AudioScriptSourceRunner] $lastDiagnostic');
      return null;
    } finally {
      rt.dispose();
    }
  }
}
