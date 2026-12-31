import 'dsl_credential_broker.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../kernel/contribution_registry.dart';
import '../network/http_client.dart';
import '../player/hiker_media_action.dart';
import '../router/hiker_action_parser.dart';
import '../toolkits/netdisk_share_resolver.dart';
import 'dsl_capability_policy.dart';
import 'dsl_episode_params_helper.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_role_dispatcher.dart';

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

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String rawUrl)? debugBareNetdiskResolverOverride;

  static String? _lastResolutionError;

  static String? consumeLastError() {
    final err = _lastResolutionError;
    _lastResolutionError = null;
    return err;
  }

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

  static bool isBareNetdiskShareUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final cleanUrl = NetdiskShareResolver.stripPushScheme(
      HikerActionParser.extractUrlAndHeaders(trimmed).url,
    );
    if (cleanUrl.isEmpty) return false;
    return NetdiskShareResolver.detectProvider(cleanUrl) != null;
  }

  static bool isOpaqueNetdiskToken(String rawUrl) =>
      NetdiskShareResolver.tryDecodeNetdiskToken(rawUrl) != null;

  /// 判断当前候选播放串是否需要交由 DSL `resolvePlay` 或网盘直链管线转换（已解析 HTTP 直链不重复解析）
  static bool needsDslResolution(String rawUrl, {Map<String, dynamic>? pageParams}) {
    final hasCtx = hasDslResolveContext(pageParams);
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (HikerActionParser.parseScriptAction(trimmed) != null) return false;
    if (trimmed.startsWith('//') || trimmed.startsWith('/') || RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      return false;
    }
    final cleanUrl = NetdiskShareResolver.stripPushScheme(
      HikerActionParser.extractUrlAndHeaders(trimmed).url,
    );
    if (cleanUrl.isEmpty) return false;
    if (!hasCtx) return NetdiskShareResolver.detectProvider(cleanUrl) != null;
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !uri.hasScheme) return true;
    final scheme = uri.scheme.toLowerCase();
    if (!_directSchemes.contains(scheme)) return true;
    if (scheme == 'http' || scheme == 'https') {
      if (_shareHosts.contains(uri.host.toLowerCase()) ||
          NetdiskShareResolver.detectProvider(cleanUrl) != null) {
        return true;
      }
      if (pageParams?['__dslAlreadyResolved'] == true) return false;
      return !DslEpisodeParamsHelper.isLikelyDirectMediaHttpUrl(cleanUrl);
    }
    return false;
  }

  static Map<String, String> buildDrawerEpisodeEntry(
    Map<dynamic, dynamic> ep, {
    required int index,
    required String payload,
    required String flag,
    required Map<String, String> urlFlags,
  }) =>
      DslEpisodeParamsHelper.buildDrawerEpisodeEntry(
        ep,
        index: index,
        payload: payload,
        flag: flag,
        urlFlags: urlFlags,
      );

  static int resolveEpisodeIndex({
    required Map<String, dynamic> scope,
    required List<Map<String, String>>? drawerEpisodes,
    required String epTitle,
  }) =>
      DslEpisodeParamsHelper.resolveEpisodeIndex(
        scope: scope,
        drawerEpisodes: drawerEpisodes,
        epTitle: epTitle,
      );

  static Map<String, dynamic>? withEpisodeParams(
    Map<String, dynamic>? baseParams,
    List<dynamic>? episodes,
    int epIndex,
  ) =>
      DslEpisodeParamsHelper.withEpisodeParams(baseParams, episodes, epIndex);

  static String resolveFlagForUrl(String rawUrl, Map<String, dynamic>? pageParams) =>
      DslEpisodeParamsHelper.resolveFlagForUrl(rawUrl, pageParams);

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

  static DslIsolateExecutor _createTrustedExecutor() => DslIsolateExecutor(
        appResolver: DslAppRepository.resolveAppById,
        capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
      );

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
    final flag = resolveFlagForUrl(rawUrl, pageParams);
    final resolvedInputs = DslEpisodeParamsHelper.buildResolvePlayInputs(
      pageParams: pageParams,
      rawUrl: rawUrl,
      flag: flag,
      route: route,
    );
    final scope = <String, dynamic>{
      'item': resolvedInputs.item,
      if (pageParams['__dslState'] is Map) 'state': Map<String, dynamic>.from(pageParams['__dslState'] as Map),
      'route': route,
      'url': rawUrl,
      if (flag.isNotEmpty) 'flag': flag,
      'params': resolvedInputs.params,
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
    final outcome = await _createTrustedExecutor().execute(
      pkg,
      pipelineName,
      scope,
      cancelToken: token,
      bypassCache: bypassCache,
    );
    return DslCredentialBroker.resolve(outcome.data, DslIsolateExecutor.principalFor(pkg));
  }

  /// 解析单个 DSL 候选播放串或裸网盘分享链接，返回带完整请求头的候选流列表
  static Future<List<HikerPlaybackEntry>> resolveEntries(
    HikerPlaybackEntry source, {
    required Map<String, dynamic>? pageParams,
    Future<void>? cancelled,
    bool bypassCache = true,
  }) async {
    _lastResolutionError = null;
    final raw = (source.rawUrl ?? source.url).trim();
    if (raw.isEmpty) return const [];
    if (!hasDslResolveContext(pageParams)) {
      if (!isBareNetdiskShareUrl(raw)) return const [];
      return _resolveBareNetdiskShare(
        raw,
        source,
        pageParams: pageParams,
        cancelled: cancelled,
        bypassCache: bypassCache,
      );
    }
    try {
      final data = await _executePipeline(
        pageParams!,
        raw,
        cancelled: cancelled,
        bypassCache: bypassCache,
      );
      if (data is Map && '${data['url'] ?? ''}'.trim().isEmpty && '${data['error'] ?? ''}'.trim().isNotEmpty) {
        _lastResolutionError = '${data['error']}'.trim();
      }
      final entries = _normalizeResolvedData(data, source);
      final expanded = <HikerPlaybackEntry>[];
      for (final entry in entries) {
        if (isBareNetdiskShareUrl(entry.url)) {
          final resolved = await _resolveBareNetdiskShare(
            entry.url,
            entry,
            pageParams: pageParams,
            cancelled: cancelled,
            bypassCache: bypassCache,
          );
          if (resolved.isNotEmpty) {
            expanded.addAll(resolved);
            continue;
          }
          if (isBareNetdiskShareUrl(entry.url)) continue;
        }
        expanded.add(entry);
      }
      if (expanded.isEmpty && isBareNetdiskShareUrl(raw)) {
        return _resolveBareNetdiskShare(raw, source, pageParams: pageParams, cancelled: cancelled, bypassCache: bypassCache);
      }
      return expanded;
    } catch (e) {
      debugPrint('[DslEpisodePlayResolver] resolveEntries failed: $e');
      if (isBareNetdiskShareUrl(raw)) {
        return _resolveBareNetdiskShare(raw, source, pageParams: pageParams, cancelled: cancelled, bypassCache: bypassCache);
      }
      return const [];
    }
  }

  static Future<List<HikerPlaybackEntry>> _resolveBareNetdiskShare(
    String rawUrl,
    HikerPlaybackEntry source, {
    Map<String, dynamic>? pageParams,
    Future<void>? cancelled,
    bool bypassCache = true,
  }) async {
    final rawClean = NetdiskShareResolver.stripPushScheme(
      HikerActionParser.extractUrlAndHeaders(rawUrl).url,
    );
    final tokenInfo = NetdiskShareResolver.tryDecodeNetdiskToken(rawClean);
    final cleanUrl = (tokenInfo != null && tokenInfo.shareUrl.isNotEmpty) ? tokenInfo.shareUrl : rawClean;
    final override = debugBareNetdiskResolverOverride;
    if (override != null) {
      final data = await override(rawClean);
      if ('${data['url'] ?? ''}'.trim().isEmpty && '${data['error'] ?? ''}'.trim().isNotEmpty) {
        _lastResolutionError = '${data['error']}'.trim();
      }
      return _normalizeResolvedData(data, source);
    }

    final trackItem = pageParams?['__dslTrackItem'] is Map
        ? Map<String, dynamic>.from(pageParams!['__dslTrackItem'] as Map)
        : const <String, dynamic>{};
    final fid = '${trackItem['fid'] ?? ''}'.trim().isNotEmpty ? '${trackItem['fid']}'.trim() : (tokenInfo?.fid ?? '');
    final shareFidToken = '${trackItem['shareFidToken'] ?? ''}'.trim().isNotEmpty
        ? '${trackItem['shareFidToken']}'.trim()
        : (tokenInfo?.shareFidToken ?? '');
    final stoken = '${trackItem['stoken'] ?? ''}'.trim().isNotEmpty ? '${trackItem['stoken']}'.trim() : (tokenInfo?.stoken ?? '');
    final pdirFid = '${trackItem['pdirFid'] ?? ''}'.trim().isNotEmpty ? '${trackItem['pdirFid']}'.trim() : (tokenInfo?.pdirFid ?? '');
    final pwd = '${trackItem['pwd'] ?? ''}'.trim().isNotEmpty ? '${trackItem['pwd']}'.trim() : (tokenInfo?.pwd ?? '');

    final token = CancelToken();
    cancelled?.whenComplete(() {
      if (!token.isCancelled) token.cancel('cancelled');
    });

    final detectedProvider = NetdiskShareResolver.detectProvider(cleanUrl);
    if (fid.isNotEmpty) {
      for (final withProtocol in [if (detectedProvider != null) true, false]) {
        try {
          final hasNetdiskRole = ContributionRegistry.instance.providers.listByRole('netdisk-provider', onlyEnabled: true).isNotEmpty;
          if (!hasNetdiskRole) break;
          final roleData = await DslRoleDispatcher.executeCallRole(
            {
              'op': 'callRole',
              'role': 'netdisk-provider',
              if (withProtocol && detectedProvider != null) 'protocol': detectedProvider,
              'pipeline': 'resolveFilePlay',
              'mode': 'first-success',
              'params': {
                'url': cleanUrl,
                'fid': fid,
                if (shareFidToken.isNotEmpty) 'shareFidToken': shareFidToken,
                if (stoken.isNotEmpty) 'stoken': stoken,
                if (pdirFid.isNotEmpty) 'pdirFid': pdirFid,
                if (pwd.isNotEmpty) 'pwd': pwd,
              },
              'fallback': null,
            },
            _createTrustedExecutor(),
            cancelToken: token,
            bypassCache: bypassCache,
          );
          final out = _normalizeResolvedData(roleData, source);
          if (out.isNotEmpty) return out;
          if (roleData is Map && '${roleData['error'] ?? ''}'.trim().isNotEmpty) {
            _lastResolutionError = '${roleData['error']}'.trim();
          }
        } catch (_) {}
      }
    } else {
      for (final withProtocol in [if (detectedProvider != null) true, false]) {
        try {
          final hasRoleProvider = ContributionRegistry.instance.providers.listByRole('stream-resolver', onlyEnabled: true).isNotEmpty;
          if (hasRoleProvider) {
            final roleData = await DslRoleDispatcher.executeCallRole(
              {
                'op': 'callRole',
                'role': 'stream-resolver',
                if (withProtocol && detectedProvider != null) 'protocol': detectedProvider,
                'pipeline': 'resolveSharePlay',
                'mode': 'first-success',
                'params': {
                  'url': cleanUrl,
                  if (pwd.isNotEmpty) 'pwd': pwd,
                },
                'fallback': null,
              },
              _createTrustedExecutor(),
              cancelToken: token,
              bypassCache: bypassCache,
            );
            final out = _normalizeResolvedData(roleData, source);
            if (out.isNotEmpty) return out;
            if (roleData is Map && '${roleData['error'] ?? ''}'.trim().isNotEmpty) {
              _lastResolutionError = '${roleData['error']}'.trim();
            }
          }
        } catch (_) {}
      }
    }

    try {
      final res = await NetdiskShareResolver.resolveSharePlay(
        cleanUrl,
        AppHttpClient.instance.dio,
        passcode: pwd,
        fid: fid,
        shareFidToken: shareFidToken,
        stoken: stoken,
        pdirFid: pdirFid,
        cancelToken: token,
      );
      if ('${res['url'] ?? ''}'.trim().isEmpty && '${res['error'] ?? ''}'.trim().isNotEmpty) {
        _lastResolutionError = '${res['error']}'.trim();
      }
      return _normalizeResolvedData(res, source);
    } catch (e) {
      debugPrint('[DslEpisodePlayResolver] bare netdisk resolve failed: $e');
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
