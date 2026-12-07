import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../player/hiker_media_action.dart';
import '../router/hiker_action_parser.dart';
import 'dsl_isolate_executor.dart';

typedef DslResolveOverride = Future<dynamic> Function({
  required String appId,
  required String pipelineName,
  required Map<String, dynamic> scope,
  bool bypassCache,
});

/// 播放器内 DeepPage DSL 未解析剧集 token / 网盘链接的惰性解析辅助器
class DslEpisodePlayResolver {
  DslEpisodePlayResolver._();

  @visibleForTesting
  static DslResolveOverride? debugResolveOverride;

  static const Set<String> _directSchemes = {
    'http',
    'https',
    'file',
    'content',
    'rtmp',
    'rtsp',
    'magnet',
    'ed2k',
  };

  static const Set<String> _shareHosts = {
    'pan.baidu.com',
    'yun.baidu.com',
    'pan.quark.cn',
    'drive.uc.cn',
    'www.alipan.com',
    'alipan.com',
    'www.aliyundrive.com',
    'aliyundrive.com',
    'cloud.189.cn',
    'www.123pan.com',
    '123pan.com',
    '115.com',
    'pan.xunlei.com',
  };

  static bool hasDslResolveContext(Map<String, dynamic>? pageParams) {
    if (pageParams == null) return false;
    final appId = '${pageParams['__dslAppId'] ?? ''}'.trim();
    final pipeline = '${pageParams['__dslResolvePlayPipeline'] ?? ''}'.trim();
    return appId.isNotEmpty && pipeline.isNotEmpty;
  }

  /// 判断当前候选播放串是否需要交由 DSL `resolvePlay` 管线转换（已解析 HTTP 直链不重复解析）
  static bool needsDslResolution(String rawUrl, {Map<String, dynamic>? pageParams}) {
    if (!hasDslResolveContext(pageParams)) return false;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (HikerActionParser.parseScriptAction(trimmed) != null) return false;
    if (trimmed.startsWith('//') || trimmed.startsWith('/') || RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      return false;
    }
    final cleanUrl = HikerActionParser.extractUrlAndHeaders(trimmed).url.trim();
    if (cleanUrl.isEmpty) return false;
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !uri.hasScheme) return true;
    final scheme = uri.scheme.toLowerCase();
    if (!_directSchemes.contains(scheme)) return true;
    if (scheme == 'http' || scheme == 'https') {
      return _shareHosts.contains(uri.host.toLowerCase());
    }
    return false;
  }

  /// 将目标剧集的 `flag` 与 `dslUrlFlags` 合并进 `pageParams`，供解析、竞速与预加载复用
  static Map<String, dynamic>? withEpisodeParams(
    Map<String, dynamic>? baseParams,
    List<dynamic>? episodes,
    int epIndex,
  ) {
    if (baseParams == null || !hasDslResolveContext(baseParams)) return baseParams;
    if (episodes == null || epIndex < 0 || epIndex >= episodes.length) return baseParams;
    final rawEp = episodes[epIndex];
    if (rawEp is! Map) return baseParams;
    final epFlag = '${rawEp['flag'] ?? ''}'.trim();
    final rawUrlFlags = '${rawEp['dslUrlFlags'] ?? ''}'.trim();
    Map<String, String>? decodedFlags;
    if (rawUrlFlags.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawUrlFlags);
        if (parsed is Map) {
          decodedFlags = {
            for (final e in parsed.entries)
              if ('${e.key}'.trim().isNotEmpty && '${e.value}'.trim().isNotEmpty)
                '${e.key}'.trim(): '${e.value}'.trim(),
          };
        }
      } catch (_) {}
    }
    if (epFlag.isEmpty && (decodedFlags == null || decodedFlags.isEmpty)) return baseParams;
    return {
      ...baseParams,
      if (epFlag.isNotEmpty) '__dslCurrentFlag': epFlag,
      if (decodedFlags != null && decodedFlags.isNotEmpty) '__dslUrlFlags': decodedFlags,
    };
  }

  static String resolveFlagForUrl(String rawUrl, Map<String, dynamic>? pageParams) {
    final trimmed = rawUrl.trim();
    final rawFlags = pageParams?['__dslUrlFlags'];
    if (rawFlags is Map) {
      final hit = rawFlags[trimmed] ?? rawFlags[rawUrl];
      if (hit != null && '$hit'.trim().isNotEmpty) return '$hit'.trim();
    }
    return '${pageParams?['__dslCurrentFlag'] ?? ''}'.trim();
  }

  static Map<String, String> _parseHeaderMap(dynamic raw) {
    dynamic src = raw;
    if (src is String && src.trim().startsWith('{')) {
      try {
        src = jsonDecode(src);
      } catch (_) {}
    }
    if (src is! Map) return const {};
    return {
      for (final e in src.entries)
        if ('${e.key}'.trim().isNotEmpty && '${e.value}'.trim().isNotEmpty)
          '${e.key}'.trim(): '${e.value}'.trim(),
    };
  }

  static Future<dynamic> _executePipeline(
    Map<String, dynamic> pageParams,
    String rawUrl, {
    Future<void>? cancelled,
    bool bypassCache = true,
  }) async {
    final appId = '${pageParams['__dslAppId'] ?? ''}'.trim();
    final pipelineName = '${pageParams['__dslResolvePlayPipeline'] ?? ''}'.trim();
    final route = pageParams['__dslRoute'] is Map
        ? Map<String, dynamic>.from(pageParams['__dslRoute'] as Map)
        : <String, dynamic>{};
    final params = pageParams['__dslResolvePlayParams'] is Map
        ? Map<String, dynamic>.from(pageParams['__dslResolvePlayParams'] as Map)
        : <String, dynamic>{};
    final flag = resolveFlagForUrl(rawUrl, pageParams);
    final trackItem = pageParams['__dslTrackItem'] is Map
        ? Map<String, dynamic>.from(pageParams['__dslTrackItem'] as Map)
        : <String, dynamic>{'url': rawUrl, if (flag.isNotEmpty) 'flag': flag};
    final scope = <String, dynamic>{
      'item': trackItem,
      if (pageParams['__dslState'] is Map) 'state': Map<String, dynamic>.from(pageParams['__dslState'] as Map),
      'route': route,
      'url': rawUrl,
      if (flag.isNotEmpty) 'flag': flag,
      'params': params,
    };
    if (debugResolveOverride != null) {
      return debugResolveOverride!(
        appId: appId,
        pipelineName: pipelineName,
        scope: scope,
        bypassCache: bypassCache,
      );
    }
    final pkg = await DslAppRepository.resolveAppById(appId);
    if (pkg == null) return null;
    final token = CancelToken();
    cancelled?.whenComplete(() {
      if (!token.isCancelled) token.cancel('cancelled');
    });
    final outcome = await DslIsolateExecutor().execute(
      pkg,
      pipelineName,
      scope,
      cancelToken: token,
      bypassCache: bypassCache,
    );
    return outcome.data;
  }

  /// 解析单个 DSL 候选播放串，返回带完整请求头的候选流列表
  static Future<List<HikerPlaybackEntry>> resolveEntries(
    HikerPlaybackEntry source, {
    required Map<String, dynamic>? pageParams,
    Future<void>? cancelled,
    bool bypassCache = true,
  }) async {
    if (!hasDslResolveContext(pageParams)) return const [];
    final raw = (source.rawUrl ?? source.url).trim();
    if (raw.isEmpty) return const [];
    try {
      final data = await _executePipeline(
        pageParams!,
        raw,
        cancelled: cancelled,
        bypassCache: bypassCache,
      );
      return _normalizeResolvedData(data, source);
    } catch (e) {
      debugPrint('[DslEpisodePlayResolver] resolveEntries failed: $e');
      return const [];
    }
  }

  /// 解析单个候选地址（供多线竞速引擎使用，返回首条可用带头条目）
  static Future<HikerPlaybackEntry?> resolveSingleUrl(
    String rawUrl, {
    required Map<String, dynamic>? pageParams,
    Map<String, String> initialHeaders = const {},
    Future<void>? cancelled,
    bool bypassCache = true,
  }) async {
    final entries = await resolveEntries(
      HikerPlaybackEntry(label: 'DSL', url: rawUrl, headers: initialHeaders),
      pageParams: pageParams,
      cancelled: cancelled,
      bypassCache: bypassCache,
    );
    return entries.isNotEmpty ? entries.first : null;
  }

  static List<HikerPlaybackEntry> _normalizeResolvedData(dynamic data, HikerPlaybackEntry source) {
    final out = <HikerPlaybackEntry>[];
    void addCandidate(String rawStr, {String? label, Map<String, String> extraHeaders = const {}}) {
      var cleaned = rawStr.trim();
      if (cleaned.startsWith('video://')) cleaned = cleaned.substring('video://'.length);
      if (isInvalidResolvedMediaUrl(cleaned)) return;
      final parsed = HikerActionParser.extractUrlAndHeaders(
        cleaned,
        initialHeaders: {...source.headers, ...extraHeaders},
      );
      if (isInvalidResolvedMediaUrl(parsed.url)) return;
      out.add(HikerPlaybackEntry(
        label: (label != null && label.isNotEmpty) ? label : source.label,
        url: parsed.url,
        headers: parsed.headers,
        audioUrl: source.audioUrl,
        subtitles: source.subtitles,
      ));
    }

    if (data is String) {
      addCandidate(data);
      return out;
    }
    if (data is! Map) return out;
    final topHeaders = _parseHeaderMap(data['header'] ?? data['headers']);
    final urls = data['urls'];
    if (urls is List) {
      for (final item in urls) {
        if (item is Map) {
          final u = '${item['url'] ?? ''}'.trim();
          final h = _parseHeaderMap(item['header'] ?? item['headers']);
          final lbl = '${item['name'] ?? item['label'] ?? ''}'.trim();
          addCandidate(u, label: lbl, extraHeaders: {...topHeaders, ...h});
        } else {
          addCandidate('$item', extraHeaders: topHeaders);
        }
      }
    }
    if (out.isEmpty && data['url'] != null) {
      addCandidate('${data['url']}', extraHeaders: topHeaders);
    }
    return out;
  }
}
