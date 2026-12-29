import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../network/http_client.dart';
import '../toolkits/danmaku_source_bridge.dart';
import 'danmaku/bilibili_danmaku_client.dart';
import 'danmaku/danmaku_fallback_search_helper.dart';
import 'danmaku/danmaku_local_cache.dart';
import 'danmaku/danmaku_match_cache.dart';
import 'danmaku/danmaku_matcher_utils.dart';
import 'danmaku/danmaku_plugin_payload_normalizer.dart';
import 'danmaku/dynamic_danmaku_plugin_coordinator.dart';
import 'danmaku_service.dart';

/// 弹幕插件匹配结果
class DanmakuMatchResult {
  final List<DanmakuItem> items;
  final String sourceLabel;
  final String? matchedTitle;

  const DanmakuMatchResult({
    required this.items,
    required this.sourceLabel,
    this.matchedTitle,
  });
}

/// 通用视频弹幕多级火箭自动识别与装载中枢 (DanmakuPluginProvider)
///
/// 遵循规范 6.3 与铁律四（中立测试器定位）：
/// - Stage 0: 源站直链/extra 自带弹幕 & 本地视频同目录同名 `.xml` 伴生弹幕；
/// - Stage 1: 本地已安装弹幕插件优先（`ContributionRegistry` `danmaku-provider` /《dm盒子》等规则）；
/// - Stage 2: 本地持久化记忆缓存（含通用词脏缓存自动清洗）；
/// - Stage 3: 弹弹play（本地文件 16MB MD5 特征库 -> 多候选剧名+集数参数级联搜索）；
/// - Stage 4: B站公开 WBI 检索 + 分集 cid 匹配 + XML 自动解压兜底。
class DanmakuPluginProvider {
  static final DanmakuPluginProvider instance = DanmakuPluginProvider._();
  DanmakuPluginProvider._();

  /// 判定目标地址是否属于直播流（排除 VOD 弹幕自动搜片以免浪费请求与刷屏超时）
  static bool isLiveStreamCandidate(String videoUrl, {Map<String, dynamic>? extra}) {
    if (extra?['isLive'] == true || '${extra?['mediaType'] ?? ''}'.trim().toLowerCase() == 'live') {
      return true;
    }
    final clean = videoUrl.split('#').first.split('?').first.trim().toLowerCase();
    if (clean.isEmpty) return false;
    if (clean.startsWith('rtmp://') || clean.startsWith('rtmps://') || clean.startsWith('rtsp://')) {
      return true;
    }
    const vodExts = ['.mp4', '.mkv', '.mov', '.avi', '.webm'];
    if (vodExts.any(clean.endsWith)) return false;
    return clean.endsWith('.flv') || clean.contains('/live/');
  }

  /// 执行本地 30 分钟缓存优先 + 五级弹幕自动识别与装载管道
  Future<DanmakuMatchResult?> loadDanmaku({
    required String videoUrl,
    required String seriesTitle,
    String episodeTitle = '',
    Map<String, dynamic>? extra,
    bool bypassLocalCache = false,
  }) async {
    final hintSeries = (extra?['__seriesTitleHint']?.toString() ?? '').trim();
    final seriesCandidates = <String>[
      if (hintSeries.isNotEmpty) hintSeries,
      if (seriesTitle.trim().isNotEmpty && seriesTitle.trim() != hintSeries) seriesTitle.trim(),
    ];
    if (seriesCandidates.isEmpty) seriesCandidates.add('');

    // 优先读取本地 30 分钟内已缓存的弹幕正文，命中则直接秒开，绝不重复向网络拉取同一剧集
    if (!bypassLocalCache) {
      final freshLocal = await DanmakuLocalCache.getFresh(
        seriesTitle: seriesCandidates.first,
        altSeriesTitles: seriesCandidates.skip(1).toList(),
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
      if (freshLocal != null && freshLocal.items.isNotEmpty) {
        return DanmakuMatchResult(
          items: freshLocal.items,
          sourceLabel: freshLocal.sourceLabel,
          matchedTitle: freshLocal.matchedTitle,
        );
      }
    }

    Future<DanmakuMatchResult> persistAndReturn(DanmakuMatchResult result, {String? matchedSeries}) async {
      await DanmakuLocalCache.put(
        seriesTitle: matchedSeries ?? seriesCandidates.first,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
        items: result.items,
        sourceLabel: result.sourceLabel,
        matchedTitle: result.matchedTitle,
      );
      return result;
    }

    // Stage 0a: 直链参数或 extra 显式自带弹幕
    final directResult = await _tryExtractDirectDanmaku(videoUrl: videoUrl, extra: extra);
    if (directResult != null && directResult.items.isNotEmpty) {
      return persistAndReturn(directResult);
    }

    // 直播流跳过点播剧集弹幕自动搜片（避免拿主播名去 dm盒子 超时报错）
    if (isLiveStreamCandidate(videoUrl, extra: extra)) {
      return null;
    }

    // Stage 0b: 本地物理视频同目录同名 `.xml` 伴生弹幕
    final localXml = await DanmakuMatchCache.tryLoadLocalSiblingXml(videoUrl);
    if (localXml != null && localXml.items.isNotEmpty) {
      return persistAndReturn(DanmakuMatchResult(
        items: localXml.items,
        sourceLabel: '本地伴生弹幕',
        matchedTitle: localXml.fileName,
      ));
    }

    // Stage 1: 优先调度用户选择的 / 已注入的动态弹幕小程序（DSL DeepApp & 海阔投影规则）
    final pluginResult = await _tryMatchFromLocalPlugin(
      videoUrl: videoUrl,
      seriesTitle: seriesCandidates.first,
      episodeTitle: episodeTitle,
      extra: extra,
    );
    if (pluginResult != null && pluginResult.items.isNotEmpty) {
      return persistAndReturn(pluginResult);
    }

    // Stage 2: 自定义 LogVar/DDP 接口轮询（按源管理排序，含 backupUrls 故障转移；仅存本地弹幕缓存避免跨服 episodeId 冲突）
    for (final ep in DanmakuSourceBridge.customApiEndpoints) {
      for (final base in ep.candidateUrls) {
        for (final s in seriesCandidates) {
          final customHit = await DanmakuService.instance.fetchDanmakuWithInfo(
            seriesTitle: s,
            episodeTitle: episodeTitle,
            baseUrlOverride: base,
          );
          if (customHit != null && customHit.items.isNotEmpty) {
            return persistAndReturn(
              DanmakuMatchResult(
                items: customHit.items,
                sourceLabel: ep.title,
                matchedTitle: '${customHit.candidate.animeTitle} ${customHit.candidate.episodeTitle}'.trim(),
              ),
              matchedSeries: s,
            );
          }
        }
      }
    }

    // Stage 2b-4: 静默默认兜底弹幕通道（对外不暴露第三方兜底品牌名）
    for (final s in seriesCandidates) {
      final cached = await DanmakuMatchCache.get(
        seriesTitle: s,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
      if (cached != null) {
        final isBili = cached.source == 'bilibili';
        if ((isBili && !DanmakuSourceBridge.isFallbackBEnabled) || (!isBili && !DanmakuSourceBridge.isFallbackAEnabled)) {
          continue;
        }
        final cachedItems = isBili
            ? await BilibiliDanmakuClient.instance.fetchCommentsByCid(cached.episodeId)
            : await DanmakuService.instance.fetchCommentsByEpisodeId(cached.episodeId);
        if (cachedItems.isNotEmpty) {
          return persistAndReturn(
            DanmakuMatchResult(
              items: cachedItems,
              sourceLabel: '默认记忆弹幕',
              matchedTitle: '${cached.animeTitle} ${cached.episodeTitle}'.trim(),
            ),
            matchedSeries: s,
          );
        }
      }
    }

    // Stage 3a: 本地物理视频 16MB MD5 特征库静默兜底
    if (DanmakuSourceBridge.isFallbackAEnabled && DanmakuMatcherUtils.isLocalFilePath(videoUrl)) {
      final hashInfo = await DanmakuMatcherUtils.computeLocalFile16MbMd5(videoUrl);
      if (hashInfo != null) {
        final hashCandidate = await DanmakuService.instance.matchByFileHash(
          fileName: '${seriesCandidates.first} $episodeTitle'.trim(),
          fileHash: hashInfo.fileHash,
          fileSize: hashInfo.fileSize,
          expectedSeriesTitle: DanmakuMatcherUtils.cleanSearchTitle(seriesCandidates.first),
        );
        if (hashCandidate != null) {
          final hashItems = await DanmakuService.instance.fetchCommentsByEpisodeId(hashCandidate.episodeId);
          if (hashItems.isNotEmpty) {
            await _saveCache(seriesCandidates.first, episodeTitle, videoUrl, hashCandidate);
            return persistAndReturn(DanmakuMatchResult(
              items: hashItems,
              sourceLabel: '默认特征弹幕',
              matchedTitle: '${hashCandidate.animeTitle} ${hashCandidate.episodeTitle}'.trim(),
            ));
          }
        }
      }
    }

    // Stage 3b: 静默在线兜底通道 A
    if (DanmakuSourceBridge.isFallbackAEnabled) {
      for (final s in seriesCandidates) {
        final ddpMatched = await DanmakuService.instance.fetchDanmakuWithInfo(
          seriesTitle: s,
          episodeTitle: episodeTitle,
        );
        if (ddpMatched != null && ddpMatched.items.isNotEmpty) {
          await _saveCache(s, episodeTitle, videoUrl, ddpMatched.candidate);
          return persistAndReturn(
            DanmakuMatchResult(
              items: ddpMatched.items,
              sourceLabel: '默认自动弹幕',
              matchedTitle: '${ddpMatched.candidate.animeTitle} ${ddpMatched.candidate.episodeTitle}'.trim(),
            ),
            matchedSeries: s,
          );
        }
      }
    }

    // Stage 4: 静默在线兜底通道 B
    if (DanmakuSourceBridge.isFallbackBEnabled) {
      for (final s in seriesCandidates) {
        final biliMatched = await BilibiliDanmakuClient.instance.autoMatch(
          seriesTitle: s,
          episodeTitle: episodeTitle,
        );
        if (biliMatched != null && biliMatched.items.isNotEmpty) {
          await _saveCache(s, episodeTitle, videoUrl, biliMatched.candidate);
          return persistAndReturn(
            DanmakuMatchResult(
              items: biliMatched.items,
              sourceLabel: '默认自动弹幕',
              matchedTitle: '${biliMatched.candidate.animeTitle} ${biliMatched.candidate.episodeTitle}'.trim(),
            ),
            matchedSeries: s,
          );
        }
      }
    }

    return null;
  }

  /// 加载用户在手动搜索面板中指定的弹幕候选，并写入记忆与本地 30 分钟弹幕缓存
  Future<DanmakuMatchResult?> loadFromCandidate({
    required DanmakuEpisodeCandidate candidate,
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) async {
    final items = candidate.source == 'bilibili'
        ? await BilibiliDanmakuClient.instance.fetchCommentsByCid(candidate.episodeId)
        : await DanmakuService.instance.fetchCommentsByEpisodeId(
            candidate.episodeId,
            baseUrlOverride: candidate.customBaseUrl,
          );
    if (items.isEmpty) return null;
    if (candidate.source != 'custom_api') {
      await _saveCache(seriesTitle, episodeTitle, videoUrl, candidate);
    }
    final res = DanmakuMatchResult(
      items: items,
      sourceLabel: candidate.sourceLabel,
      matchedTitle: '${candidate.animeTitle} ${candidate.episodeTitle}'.trim(),
    );
    await DanmakuLocalCache.put(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      videoUrl: videoUrl,
      items: items,
      sourceLabel: res.sourceLabel,
      matchedTitle: res.matchedTitle,
    );
    return res;
  }

  /// 列举当前已动态注入的所有 `danmaku-provider` 小程序
  Future<List<DanmakuInjectedPluginInfo>> listInjectedPlugins() =>
      DynamicDanmakuPluginCoordinator.listInjectedProviders();

  /// 设置并持久化用户首选的默认弹幕插件（下次自动识别优先调度）
  Future<void> setPreferredPlugin(String? providerId) =>
      DynamicDanmakuPluginCoordinator.setPreferredProviderId(providerId);

  /// 检索已注入的动态弹幕小程序候选剧目/分集（无插件命中且允许兜底时检索默认弹幕库）
  Future<List<DanmakuPluginSearchCandidate>> searchPluginCandidates({
    required String keyword,
    String? providerIdFilter,
    String? seriesTitle,
    String? episodeTitle,
    String? videoUrl,
    bool includeFallbackOnEmpty = false,
  }) async {
    final results = await DynamicDanmakuPluginCoordinator.searchCandidates(
      keyword: keyword,
      providerIdFilter: providerIdFilter,
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      videoUrl: videoUrl,
    );
    if (results.isNotEmpty || !includeFallbackOnEmpty || (providerIdFilter != null && providerIdFilter.isNotEmpty)) {
      return results;
    }
    return DanmakuFallbackSearchHelper.searchCandidates(
      keyword: keyword,
      episodeTitle: episodeTitle,
    );
  }

  /// 展开可折叠的剧目候选条目（如《dm盒子》频道搜剧结果 -> 具体分集）
  Future<List<DanmakuPluginSearchCandidate>> expandPluginCandidate(
    DanmakuPluginSearchCandidate candidate,
  ) =>
      DynamicDanmakuPluginCoordinator.expandCandidate(candidate);

  /// 装载用户手动选中的动态弹幕插件分集，并写入本地 30 分钟缓存
  Future<DanmakuMatchResult?> loadPluginCandidate({
    required DanmakuPluginSearchCandidate candidate,
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) async {
    final fallbackCand = DanmakuFallbackSearchHelper.toEpisodeCandidate(candidate);
    if (fallbackCand != null) {
      return loadFromCandidate(
        candidate: fallbackCand,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
    }
    final res = await DynamicDanmakuPluginCoordinator.loadPluginCandidate(
      candidate,
      loadTarget: (target, label) => loadDanmakuFromTarget(target, label: label),
    );
    if (res == null || res.items.isEmpty) return null;
    unawaited(DanmakuLocalCache.put(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      videoUrl: videoUrl,
      items: res.items,
      sourceLabel: res.sourceLabel,
      matchedTitle: res.matchedTitle,
    ));
    return res;
  }

  /// 通过路径/URL 加载 XML 或 JSON 弹幕
  Future<DanmakuMatchResult?> loadDanmakuFromTarget(String pathStr, {required String label}) =>
      _loadDanmakuFromPath(pathStr, label: label);

  /// 手动导入本地 XML/JSON 弹幕文件
  Future<DanmakuMatchResult?> loadFromLocalFilePath(String filePath) =>
      _loadDanmakuFromPath(filePath, label: '本地导入弹幕');

  Future<void> _saveCache(
    String seriesTitle,
    String episodeTitle,
    String videoUrl,
    DanmakuEpisodeCandidate candidate,
  ) {
    return DanmakuMatchCache.put(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      videoUrl: videoUrl,
      entry: DanmakuCacheEntry(
        source: candidate.source,
        episodeId: candidate.episodeId,
        animeTitle: candidate.animeTitle,
        episodeTitle: candidate.episodeTitle,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<DanmakuMatchResult?> _tryExtractDirectDanmaku({
    required String videoUrl,
    Map<String, dynamic>? extra,
  }) async {
    String? danmakuTarget;
    if (extra != null) {
      danmakuTarget = extra['danmaku']?.toString() ?? extra['danmu']?.toString();
    }
    if ((danmakuTarget == null || danmakuTarget.trim().isEmpty) && videoUrl.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(videoUrl.trim());
        if (decoded is Map) {
          danmakuTarget = decoded['danmaku']?.toString() ?? decoded['danmu']?.toString();
        }
      } catch (_) {}
    }
    if (danmakuTarget == null || danmakuTarget.trim().isEmpty) {
      final match = RegExp(r'[;#]danma?ku=([^;#&]+)', caseSensitive: false).firstMatch(videoUrl);
      if (match != null) {
        final raw = match.group(1) ?? '';
        try { danmakuTarget = Uri.decodeComponent(raw); } catch (_) { danmakuTarget = raw; }
      }
    }
    if (danmakuTarget == null || danmakuTarget.trim().isEmpty) return null;
    return _loadDanmakuFromPath(danmakuTarget.trim(), label: '源站自带');
  }

  Future<DanmakuMatchResult?> _tryMatchFromLocalPlugin({
    required String videoUrl,
    required String seriesTitle,
    required String episodeTitle,
    Map<String, dynamic>? extra,
  }) {
    return DynamicDanmakuPluginCoordinator.tryAutoMatch(
      videoUrl: videoUrl,
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      extra: extra,
      loadTarget: (target, label) => loadDanmakuFromTarget(target, label: label),
    );
  }

  Future<DanmakuMatchResult?> _loadDanmakuFromPath(String pathStr, {required String label}) async {
    try {
      var content = '';
      if (pathStr.startsWith('http://') || pathStr.startsWith('https://')) {
        final resp = await AppHttpClient.instance.dio.get<List<int>>(
          pathStr,
          options: Options(
            responseType: ResponseType.bytes,
            sendTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 5),
          ),
        );
        final bytes = resp.data;
        if (bytes != null && bytes.isNotEmpty) {
          content = BilibiliDanmakuClient.decodeXmlBytes(bytes);
          if (content.isEmpty) content = utf8.decode(bytes, allowMalformed: true);
        }
      } else if (pathStr.startsWith('hiker://files/')) {
        final file = EngineFileSystemBridge.resolveReadableHikerFile(pathStr) ??
            EngineFileSystemBridge.resolveHikerFile(pathStr);
        if (file != null && await file.exists()) content = await file.readAsString();
      } else if (DanmakuMatcherUtils.isLocalFilePath(pathStr) || pathStr.startsWith('file://')) {
        final normalized = DanmakuMatcherUtils.normalizeLocalPath(pathStr);
        final candidates = <String>[
          normalized,
          EngineFileSystemBridge.sanitizeBasenameForOs(normalized),
        ];
        final brokenPrefix = RegExp(r'/cache/danmu([^/\\]+\.(?:xml|json))$', caseSensitive: false);
        for (final c in List<String>.of(candidates)) {
          final norm = c.replaceAll('\\', '/');
          final m = brokenPrefix.firstMatch(norm);
          if (m != null) {
            final repaired = norm.replaceFirst(brokenPrefix, '/cache/danmu/${m.group(1)}');
            candidates.add(repaired);
            candidates.add(EngineFileSystemBridge.sanitizeBasenameForOs(repaired));
          }
        }
        File? hit;
        for (final p in candidates.toSet()) {
          try {
            final f = File(p);
            if (await f.exists()) {
              hit = f;
              break;
            }
          } catch (_) {}
        }
        if (hit != null) content = await hit.readAsString();
      }

      if (content.isEmpty) return null;
      if (content.contains('<d')) {
        final items = (await DanmakuItem.parseXmlDanmakuAsync(content))..sort((a, b) => a.time.compareTo(b.time));
        if (items.isNotEmpty) return DanmakuMatchResult(items: items, sourceLabel: label);
      }
      final trimmed = content.trimLeft();
      if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
        final dynamic decoded = jsonDecode(trimmed);
        if (decoded is List) {
          final items = decoded.whereType<List>().map(DanmakuItem.fromDdpList).toList()
            ..sort((a, b) => a.time.compareTo(b.time));
          if (items.isNotEmpty) return DanmakuMatchResult(items: items, sourceLabel: label);
        }
        return DanmakuPluginPayloadNormalizer.normalizeDanmakuPayload(
          decoded,
          defaultLabel: label,
          loadTarget: (target, nextLabel) => loadDanmakuFromTarget(target, label: nextLabel),
        );
      }
    } catch (_) {}
    return null;
  }
}
