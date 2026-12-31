import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../browser/service/x5_rule_uri_parser.dart';
import '../database/app_database.dart';
import '../dsl/dsl_episode_play_resolver.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../router/hiker_action_parser.dart';
import 'media_url_expiry_guard.dart';

final Map<String, Future<String?>> _inFlightMediaActions = {};
final Map<String, ({String? result, DateTime savedAt})> _mediaActionCache = {};
const Duration _mediaActionCacheTtl = Duration(seconds: 25);

@visibleForTesting
Future<String?> Function(String url)? debugExecuteMediaActionOverride;

@visibleForTesting
Future<String?> Function(String url, Future<void>? cancelled)?
    debugExecuteMediaActionWithCancelOverride;

/// 清理媒体动作短效解析缓存（仅在手动重试或防盗链失效自愈时调用）
void clearHikerMediaActionCache() => _mediaActionCache.clear();

final _audioProxyExtQuery = RegExp(
  r'^(?:mp3|m4a|m4b|flac|aac|wav|ogg|oga|opus|wma|ape|amr|audio)$',
  caseSensitive: false,
);
final _audioProxyLevelQuery = RegExp(
  r'^(?:standard|higher|exhigh|lossless|hires|jyeffect|sky|jymaster|dolby|128k?|320k?|flac|flac24bit|sq|hr|pq|hq)$',
  caseSensitive: false,
);

/// 判断动态 `.php` 代理地址（如 LX 音源返回的 `wy.php?type=mp3&id=...`）是否为合法音频流
bool isLikelyDynamicAudioProxy(
  Uri uri, {
  Map<String, dynamic>? pageParams,
  String? detailUrl,
}) {
  if (!RegExp(r'\.php$', caseSensitive: false).hasMatch(uri.path)) return false;
  final qp = uri.queryParameters;
  for (final k in const ['type', 'format', 'fmt', 'ext', 'media']) {
    final v = (qp[k] ?? '').trim();
    if (v.isNotEmpty && _audioProxyExtQuery.hasMatch(v)) return true;
  }
  final mime = (qp['mime'] ?? '').trim().toLowerCase();
  if (mime.startsWith('audio/') || mime.startsWith('audio%2f')) return true;
  for (final k in const ['level', 'br', 'quality', 'bitrate']) {
    final v = (qp[k] ?? '').trim();
    if (v.isNotEmpty && _audioProxyLevelQuery.hasMatch(v)) return true;
  }
  if ('${pageParams?['sourceSummary'] ?? ''}'.trim().isNotEmpty) return true;
  return '${pageParams?['mediaType'] ?? ''}'.toLowerCase() == 'audio' ||
      Uri.tryParse(detailUrl ?? '')?.queryParameters['mediaType']?.toLowerCase() == 'audio';
}

/// 判断 @lazyRule 求值产物是否为非流媒体的错误提示或纯 UI 交互协议（如 toast://解析失败、hiker://empty）
bool isInvalidResolvedMediaUrl(String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty) return true;
  final lower = trimmed.toLowerCase();
  if (lower == 'undefined' || lower == 'null' || lower == 'false' || lower == 'hiker://empty') {
    return true;
  }
  return lower.startsWith('toast://') ||
      lower.startsWith('copy://') ||
      lower.startsWith('share://') ||
      lower.startsWith('input://') ||
      lower.startsWith('select://') ||
      lower.startsWith('confirm://') ||
      lower.startsWith('refresh://') ||
      lower.startsWith('back://') ||
      lower.startsWith('rule://') ||
      lower.startsWith('hiker://page/') ||
      lower.startsWith('hiker://search') ||
      lower.startsWith('javascript:') ||
      lower.startsWith('about:');
}

/// Resolves an episode for initial playback, queue changes and token refresh.
Future<String?> resolveHikerMediaAction(
  String url, {
  required String? ruleTitle,
  HikerRule? rule,
  String? detailUrl,
  int? position,
  Map<String, dynamic>? pageParams,
  Future<void>? cancelled,
  bool bypassCache = false,
}) {
  final action = HikerActionParser.parseScriptAction(url);
  if (action == null) return Future.value(url);

  final cacheKey = '${ruleTitle ?? ''}|${detailUrl ?? ''}|${position ?? -1}|${url.trim()}';
  if (bypassCache) {
    _mediaActionCache.remove(cacheKey);
  } else {
    final cached = _mediaActionCache[cacheKey];
    if (cached != null) {
      if (DateTime.now().difference(cached.savedAt) <= _mediaActionCacheTtl) {
        return Future.value(cached.result);
      }
      _mediaActionCache.remove(cacheKey);
    }
    final existing = _inFlightMediaActions[cacheKey];
    if (existing != null) return existing;
  }

  final future = (debugExecuteMediaActionWithCancelOverride != null
          ? debugExecuteMediaActionWithCancelOverride!(url, cancelled)
          : debugExecuteMediaActionOverride != null
              ? debugExecuteMediaActionOverride!(url)
              : _executeHikerMediaAction(
              action: action,
              ruleTitle: ruleTitle,
              rule: rule,
              detailUrl: detailUrl,
              position: position,
              pageParams: pageParams,
              cancelled: cancelled,
            ))
      .then((res) async {
    if (res != null && !isInvalidResolvedMediaUrl(res)) {
      if (!bypassCache && ruleTitle != null && MediaUrlExpiryGuard.isLikelyExpired(res)) {
        debugPrint('[HikerMediaAction] 检测到过期签名直链，自动清缓存重拉: $ruleTitle');
        await AppDatabase.instance.clearRulePlayCachesForUrl(ruleTitle, [res]);
        HikerIsolateWarmPool.instance.invalidateRule(ruleTitle);
        final refreshed = await resolveHikerMediaAction(
          url,
          ruleTitle: ruleTitle,
          rule: rule,
          detailUrl: detailUrl,
          position: position,
          pageParams: pageParams,
          cancelled: cancelled,
          bypassCache: true,
        );
        if (refreshed != null && !isInvalidResolvedMediaUrl(refreshed)) {
          return refreshed;
        }
      }
      _mediaActionCache[cacheKey] = (result: res, savedAt: DateTime.now());
      if (_mediaActionCache.length > 48) {
        _mediaActionCache.remove(_mediaActionCache.keys.first);
      }
      return res;
    }
    return null;
  }).whenComplete(() {
    _inFlightMediaActions.remove(cacheKey);
  });

  if (!bypassCache) {
    _inFlightMediaActions[cacheKey] = future;
  }
  return future;
}

Future<String?> _executeHikerMediaAction({
  required HikerScriptAction action,
  required String? ruleTitle,
  HikerRule? rule,
  String? detailUrl,
  int? position,
  Map<String, dynamic>? pageParams,
  Future<void>? cancelled,
}) async {
  final activeRule = rule ??
      (ruleTitle == null
          ? null
          : (AppDatabase.getCachedRuleByTitle(ruleTitle) ??
              await AppDatabase.instance.getRuleByTitle(ruleTitle)));
  if (activeRule == null) return null;

  var isCancelled = false;
  final runner = HikerIsolateRunner.acquire(rule: activeRule);
  cancelled?.then((_) {
    isCancelled = true;
    runner.dispose();
  }).ignore();
  final input = action.baseUrl.replaceFirst('#noLoading#', '');
  final pageUrl = detailUrl ?? activeRule.url;
  try {
    await runner.initSandbox(
      currentUrl: pageUrl,
      input: input == 'hiker://empty' ? '' : input,
      myIndex: position,
      prefetchUrl: false,
      initialPageParams: {
        ...?Uri.tryParse(pageUrl)?.queryParameters,
        ...?pageParams,
      },
    );
    final items = await runner.executeCode('js:${action.executionCode}',
        fromAction: true);
    final streams =
        items.where((item) => !isInvalidResolvedMediaUrl(item.url)).toList();
    if (streams.isEmpty) return null;
    if (streams.length == 1) return streams.single.url;
    return jsonEncode({
      'urls': streams.map((item) => item.url).toList(),
      'names': streams.map((item) => item.title).toList(),
    });
  } finally {
    if (isCancelled) {
      runner.dispose();
    } else {
      runner.recycleOrDispose();
    }
  }
}

Future<HikerUrlWithHeaders?> resolveHikerAudioSource(
  String url, {
  required String? ruleTitle,
  HikerRule? rule,
  String? detailUrl,
  int? position,
  Map<String, dynamic>? pageParams,
  Future<void>? cancelled,
}) async {
  Future<HikerUrlWithHeaders?> resolve(
      String raw, Map<String, String> headers, int remaining) async {
    if (remaining == 0) return null;
    final entries = HikerActionParser.parsePlaybackPayload(raw);
    for (final entry in entries) {
      final source = await resolve(entry.rawUrl ?? entry.url,
          {...headers, ...entry.headers}, remaining - 1);
      if (source != null) {
        return HikerUrlWithHeaders(
          url: source.url,
          headers: source.headers,
          lyric: source.lyric ?? entry.lyric,
        );
      }
    }
    if (entries.isNotEmpty) return null;

    if (DslEpisodePlayResolver.needsDslResolution(raw, pageParams: pageParams)) {
      final dslEntry = await DslEpisodePlayResolver.resolveSingleUrl(
        raw,
        pageParams: pageParams,
        initialHeaders: headers,
        cancelled: cancelled,
      );
      if (dslEntry != null) {
        return HikerUrlWithHeaders(
          url: dslEntry.url,
          headers: dslEntry.headers,
          lyric: dslEntry.lyric,
        );
      }
      return null;
    }

    final result = await resolveHikerMediaAction(
      raw,
      ruleTitle: ruleTitle,
      rule: rule,
      detailUrl: detailUrl,
      position: position,
      pageParams: pageParams,
      cancelled: cancelled,
    );
    if (result == null) return null;
    if (result != raw) return resolve(result, headers, remaining - 1);

    final source =
        HikerActionParser.extractUrlAndHeaders(raw, initialHeaders: headers);
    final uri = Uri.tryParse(source.url);
    final knownMedia =
        HikerActionParser.parseMediaNavigation(raw, preferAudio: true);
    final hasExplicitAudioKind = knownMedia?.kind == HikerNavKind.audio ||
        (uri != null &&
            isLikelyDynamicAudioProxy(
              uri,
              pageParams: pageParams,
              detailUrl: detailUrl,
            ));
    if (uri == null ||
        source.url.isEmpty ||
        (!hasExplicitAudioKind &&
            RegExp(r'\.(?:html?|php|jsp)$', caseSensitive: false)
                .hasMatch(uri.path))) {
      return null;
    }
    final isLocal = source.url.startsWith('/') ||
        RegExp(r'^[a-z]:[/\\]', caseSensitive: false).hasMatch(source.url);
    return knownMedia?.kind != HikerNavKind.video &&
            (isLocal ||
                const {'https', 'http', 'file', 'rtsp', 'rtmp'}
                    .contains(uri.scheme))
        ? source
        : null;
  }

  return resolve(url, const {}, 5);
}

/// Keeps the original route alongside the parsed headers for lazily resolved lines.
List<HikerPlaybackEntry> hikerVideoChoices(String raw) {
  final payload = HikerActionParser.parsePlaybackPayload(raw);
  if (payload.isNotEmpty) return payload;
  return [HikerPlaybackEntry(label: '默认线路', url: raw)];
}

bool needsHikerVideoResolution(String url, {Map<String, dynamic>? pageParams}) {
  return HikerActionParser.parseScriptAction(url) != null ||
      HikerActionParser.parseNavigation(url).kind == HikerNavKind.browser ||
      _isVideoPage(url) ||
      DslEpisodePlayResolver.needsDslResolution(url, pageParams: pageParams);
}

bool _isVideoPage(String raw) => HikerBrowserService.isWebVideoPage(raw);

String _unwrapVideo(String url) {
  if (url.startsWith('video://')) return url.substring('video://'.length);
  if (url.startsWith('hiker://video')) {
    final suffix = url.substring('hiker://video'.length);
    if (suffix.startsWith('?url=')) {
      return Uri.tryParse(url)?.queryParameters['url'] ?? suffix;
    }
    return suffix;
  }
  return url;
}

/// Resolves one selected source. Native-style fallback stays scoped to that source
/// and each of its returned variants retains the headers declared by the rule.
Future<List<HikerPlaybackEntry>> resolveHikerVideoSource(
  HikerPlaybackEntry source, {
  required String? ruleTitle,
  required String? detailUrl,
  HikerRule? rule,
  Map<String, dynamic>? pageParams,
  required int position,
  required Future<void> cancelled,
}) async {
  Future<List<HikerPlaybackEntry>> resolve(
      HikerPlaybackEntry entry, int remaining, {Map<String, dynamic>? curParams}) async {
    if (remaining == 0) return const [];
    final raw = entry.rawUrl ?? entry.url;
    if (DslEpisodePlayResolver.needsDslResolution(raw, pageParams: curParams)) {
      final dslEntries = await DslEpisodePlayResolver.resolveEntries(
        entry,
        pageParams: curParams,
        cancelled: cancelled,
      );
      if (dslEntries.isEmpty) return const [];
      final nextParams = curParams == null
          ? const {'__dslAlreadyResolved': true}
          : {...curParams, '__dslAlreadyResolved': true};
      final expanded = <HikerPlaybackEntry>[];
      for (final item in dslEntries) {
        if (needsHikerVideoResolution(item.url, pageParams: nextParams)) {
          expanded.addAll(await resolve(item, remaining - 1, curParams: nextParams));
        } else {
          expanded.add(item);
        }
      }
      return expanded;
    }
    final action = HikerActionParser.parseScriptAction(raw);
    if (action != null) {
      var result = await resolveHikerMediaAction(raw,
          ruleTitle: ruleTitle,
          rule: rule,
          pageParams: curParams,
          detailUrl: detailUrl,
          position: position,
          cancelled: cancelled);
      // 首次求值因短暂握手/Cookie 预热失败或回落 video:// 时，绕过缓存轻重试一次再走慢速嗅探
      if (result == null || result == raw || result.startsWith('video://')) {
        final retried = await resolveHikerMediaAction(
          raw,
          ruleTitle: ruleTitle,
          rule: rule,
          pageParams: curParams,
          detailUrl: detailUrl,
          position: position,
          cancelled: cancelled,
          bypassCache: true,
        );
        if (retried != null && retried != raw && !retried.startsWith('video://')) {
          result = retried;
        }
      }
      if (result == null || result == raw) {
        final input = action.baseUrl.replaceFirst('#noLoading#', '');
        final uri = Uri.tryParse(input);
        if (uri == null ||
            !const {'http', 'https'}.contains(uri.scheme) ||
            !_isVideoPage(input)) return const [];
        return resolve(
            HikerPlaybackEntry(
              label: entry.label,
              url: input,
              headers: entry.headers,
              audioUrl: entry.audioUrl,
              subtitles: entry.subtitles,
            ),
            remaining - 1,
            curParams: curParams);
      }
      final variants = hikerVideoChoices(result);
      final resolved = <HikerPlaybackEntry>[];
      for (final variant in variants) {
        resolved.addAll(await resolve(
            HikerPlaybackEntry(
              label: variants.length > 1 ? variant.label : entry.label,
              url: variant.url,
              rawUrl: variant.rawUrl,
              headers: {...entry.headers, ...variant.headers},
              audioUrl: variant.audioUrl ?? entry.audioUrl,
              subtitles: variant.subtitles.isNotEmpty ? variant.subtitles : entry.subtitles,
            ),
            remaining - 1,
            curParams: curParams));
      }
      return resolved;
    }

    final browser = HikerActionParser.parseNavigation(raw);
    final isBrowser = browser.kind == HikerNavKind.browser;
    final parsedX5 = isBrowser
        ? X5RuleUriParser.parse(raw, initialHeaders: entry.headers)
        : null;
    final url = _unwrapVideo(isBrowser ? parsedX5!.url : raw);
    final target = isBrowser
        ? HikerUrlWithHeaders(url: url, headers: parsedX5!.headers)
        : HikerActionParser.extractUrlAndHeaders(url,
            initialHeaders: entry.headers);
    final uri = Uri.tryParse(target.url);
    if (uri == null || !const {'http', 'https', 'file'}.contains(uri.scheme)) {
      return const [];
    }
    if (uri.scheme != 'file' && (isBrowser || _isVideoPage(raw))) {
      final sniffed = await HikerBrowserService.instance.sniffMediaUrl(
        targetUrl: target.url,
        headers: target.headers,
        cancelled: cancelled,
        innerJs: parsedX5?.innerJs,
      );
      return sniffed == null
          ? const []
          : [
              HikerPlaybackEntry(
                  label: entry.label,
                  url: sniffed.url,
                  headers: sniffed.headers,
                  audioUrl: entry.audioUrl,
                  subtitles: entry.subtitles),
            ];
    }
    return [
      HikerPlaybackEntry(
          label: entry.label,
          url: target.url,
          headers: target.headers,
          audioUrl: entry.audioUrl,
          subtitles: entry.subtitles)
    ];
  }

  return resolve(source, 4, curParams: pageParams);
}
