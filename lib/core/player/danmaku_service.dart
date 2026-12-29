import 'dart:convert';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../network/http_client.dart';
import '../toolkits/danmaku_source_bridge.dart';
import 'danmaku/danmaku_matcher_utils.dart';
import 'danmaku/logvar_danmaku_api_helper.dart';

/// 弹幕实体数据模型
class DanmakuItem {
  final double time; // 弹幕出现时间 (秒)
  final int mode; // 1: 滚动, 4: 底部, 5: 顶部
  final Color color; // 弹幕颜色
  final String text; // 弹幕文本

  const DanmakuItem({
    required this.time,
    required this.mode,
    required this.color,
    required this.text,
  });

  /// 归一化弹幕模式：仅保留滚动(1)、底部静止(4)、顶部静止(5)，其余异常模式统一回退为滚动(1)
  static int normalizeMode(int rawMode) => (rawMode == 4 || rawMode == 5) ? rawMode : 1;

  factory DanmakuItem.fromDdpList(List<dynamic> list) {
    final time = (list.isNotEmpty && list[0] is num) ? (list[0] as num).toDouble() : 0.0;
    final rawMode = (list.length > 1 && list[1] is num) ? (list[1] as num).toInt() : 1;
    final mode = normalizeMode(rawMode);
    final colorVal = (list.length > 2 && list[2] is num) ? (list[2] as num).toInt() : 0xFFFFFF;
    final text = list.length > 4 ? list[4].toString() : (list.length > 1 ? list.last.toString() : '');

    return DanmakuItem(
      time: time,
      mode: mode,
      color: Color(0xFF000000 | colorVal),
      text: text,
    );
  }

  /// 解析海阔 / B站标准 XML 弹幕格式（支持 XML 实体反转义）
  /// 格式如: `<d p="12.345,1,25,16777215,...">弹幕内容</d>`
  static List<DanmakuItem> parseXmlDanmaku(String xmlText) {
    if (xmlText.isEmpty || !xmlText.contains('<d')) return const [];
    final items = <DanmakuItem>[];
    final pattern = RegExp(r'<d\s+p="([^"]+)">([^<]*)</d>', caseSensitive: false);
    for (final match in pattern.allMatches(xmlText)) {
      final pStr = match.group(1);
      final rawText = match.group(2)?.trim() ?? '';
      if (pStr == null || rawText.isEmpty) continue;

      final parts = pStr.split(',');
      final time = parts.isNotEmpty ? (double.tryParse(parts[0]) ?? 0.0) : 0.0;
      final mode = normalizeMode(parts.length > 1 ? (int.tryParse(parts[1]) ?? 1) : 1);
      final colorVal = parts.length > 3 ? (int.tryParse(parts[3]) ?? 0xFFFFFF) : 0xFFFFFF;
      final text = DanmakuMatcherUtils.unescapeXmlEntities(rawText);

      items.add(DanmakuItem(
        time: time,
        mode: mode,
        color: Color(0xFF000000 | colorVal),
        text: text,
      ));
    }
    return items;
  }

  /// 大体积 XML（>32KB）自动卸载至后台 Isolate 解析，避免主线程冻结视频画面
  static Future<List<DanmakuItem>> parseXmlDanmakuAsync(String xmlText) async {
    if (xmlText.isEmpty || !xmlText.contains('<d')) return const [];
    if (kIsWeb || xmlText.length <= 32768) return parseXmlDanmaku(xmlText);
    try {
      return await Isolate.run(() => parseXmlDanmaku(xmlText));
    } catch (_) {
      return parseXmlDanmaku(xmlText);
    }
  }

  /// 合并同一短时间窗内完全相同的刷屏弹幕（保留时间升序与不同内容）
  static List<DanmakuItem> dedupeBurstSpam(
    List<DanmakuItem> sortedItems, {
    double windowSec = 3.0,
    int maxSameText = 2,
  }) {
    if (sortedItems.length <= maxSameText || windowSec <= 0 || maxSameText <= 0) return sortedItems;
    final out = <DanmakuItem>[];
    final recentByText = <String, List<double>>{};
    double lastPruneTime = sortedItems.first.time;
    for (final item in sortedItems) {
      final text = item.text.trim();
      if (text.isEmpty) continue;
      if (item.time - lastPruneTime >= windowSec) {
        final cutoff = item.time - windowSec;
        recentByText.removeWhere((_, ts) {
          ts.removeWhere((t) => t < cutoff);
          return ts.isEmpty;
        });
        lastPruneTime = item.time;
      }
      final bucket = recentByText.putIfAbsent(text, () => <double>[]);
      bucket.removeWhere((t) => item.time - t > windowSec);
      if (bucket.length >= maxSameText) continue;
      bucket.add(item.time);
      out.add(item);
    }
    return out;
  }
}

/// 弹弹play (DDP) 弹幕双擎网关与免鉴权镜像调度中枢
///
/// 遵循规范 6.3：
/// 1. Weeblify 免鉴权镜像优先 (`/ddp/v1?path=/v2/...`) + 官方通道热备；
/// 2. 遭遇 HTTP 429 限流时自动触发 60 秒熔断，全量由镜像接管；
/// 3. 支持 16MB Hash 特征匹配、多候选剧名与 `episode` 显式参数检索（突破 201 集截断）。
class DanmakuService {
  static final DanmakuService instance = DanmakuService._init();
  DanmakuService._init();

  static const String _weeblifyGatewayOrigin = 'https://api.danmaku.weeblify.app';
  static const String _officialHost = 'https://api.dandanplay.net/api/v2';

  int _circuitBreakerUntilMs = 0;

  bool get isCircuitBreakerActive => DateTime.now().millisecondsSinceEpoch < _circuitBreakerUntilMs;

  String cleanSearchTitle(String title) => DanmakuMatcherUtils.cleanSearchTitle(title);

  int? extractEpisodeIndex(String title) => DanmakuMatcherUtils.extractEpisodeNumber(title);

  /// 构建双擎或自定义 LogVar/DDP 请求 URL（自动识别 Weeblify 网关与 `/api/v2/...` 直连）
  @visibleForTesting
  String buildRequestUrl({
    required bool isWeeblify,
    required String apiPath,
    Map<String, String> query = const {},
    String? baseUrlOverride,
  }) {
    final override = baseUrlOverride?.trim() ?? '';
    if (override.isNotEmpty) {
      return LogVarDanmakuApiHelper.buildEndpointUrl(baseUrl: override, apiPath: apiPath, query: query);
    }
    if (isWeeblify) {
      final mirror = DanmakuSourceBridge.fallbackAGatewayOverride;
      return LogVarDanmakuApiHelper.buildEndpointUrl(
        baseUrl: mirror.isNotEmpty ? mirror : _weeblifyGatewayOrigin,
        apiPath: apiPath,
        query: query,
      );
    }
    return LogVarDanmakuApiHelper.buildEndpointUrl(
      baseUrl: _officialHost,
      apiPath: apiPath,
      query: query,
    );
  }

  /// 16MB MD5 特征库精准匹配（用于本地视频文件）
  Future<DanmakuEpisodeCandidate?> matchByFileHash({
    required String fileName,
    required String fileHash,
    required int fileSize,
    String expectedSeriesTitle = '',
  }) async {
    if (fileHash.isEmpty) return null;
    final modes = isCircuitBreakerActive ? [true] : [true, false];
    final payload = {
      'fileName': fileName,
      'fileHash': fileHash,
      'fileSize': fileSize,
      'videoDuration': 0,
      'matchMode': 'hashAndFileName',
    };

    for (final isWeeblify in modes) {
      try {
        final url = buildRequestUrl(isWeeblify: isWeeblify, apiPath: '/match');
        final resp = await AppHttpClient.instance.dio.post<dynamic>(
          url,
          data: payload,
          options: Options(
            headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'},
            sendTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 5),
            validateStatus: (s) => s != null && s < 500,
          ),
        );
        if (resp.statusCode == 429) {
          _tripCircuitBreaker();
          continue;
        }
        if (resp.statusCode != 200) continue;
        final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
        if (data is! Map || data['matches'] is! List || (data['matches'] as List).isEmpty) continue;

        final isStrict = data['isMatched'] == true;
        final best = (data['matches'] as List).first;
        if (best is! Map) continue;
        final epId = (best['episodeId'] is num) ? (best['episodeId'] as num).toInt() : 0;
        final animeTitle = best['animeTitle']?.toString() ?? '';
        final epTitle = best['episodeTitle']?.toString() ?? '';
        if (epId <= 0) continue;

        final canAccept = isStrict ||
            (expectedSeriesTitle.isNotEmpty && DanmakuMatcherUtils.isTitleRelated(animeTitle, expectedSeriesTitle));
        if (canAccept) {
          return DanmakuEpisodeCandidate(
            source: 'dandanplay',
            sourceLabel: isStrict ? '弹弹play特征命中' : '弹弹play智能匹配',
            episodeId: epId,
            animeTitle: animeTitle,
            episodeTitle: epTitle,
          );
        }
      } catch (e) {
        if (e.toString().contains('429')) _tripCircuitBreaker();
      }
    }
    return null;
  }

  /// 依据片名与集数多候选级联匹配最佳分集并拉取弹幕（支持传入自定义 LogVar/DDP 基地址）
  Future<({DanmakuEpisodeCandidate candidate, List<DanmakuItem> items})?> fetchDanmakuWithInfo({
    required String seriesTitle,
    String episodeTitle = '',
    String? baseUrlOverride,
  }) async {
    try {
      final candidate = await _matchEpisodeCandidate(seriesTitle, episodeTitle, baseUrlOverride: baseUrlOverride);
      if (candidate == null) return null;
      final items = await fetchCommentsByEpisodeId(candidate.episodeId, baseUrlOverride: baseUrlOverride);
      if (items.isEmpty) return null;
      return (candidate: candidate, items: items);
    } catch (_) {
      return null;
    }
  }

  /// 向后兼容入口：依据片名与集数智能拉取弹幕列表
  Future<List<DanmakuItem>> fetchDanmaku({
    required String seriesTitle,
    String episodeTitle = '',
  }) async {
    final res = await fetchDanmakuWithInfo(seriesTitle: seriesTitle, episodeTitle: episodeTitle);
    return res?.items ?? const [];
  }

  /// 为手动搜索面板检索弹弹play或自定义 LogVar/DDP 可选分集列表
  Future<List<DanmakuEpisodeCandidate>> searchCandidatesForUi(
    String keyword, {
    int? episode,
    String? baseUrlOverride,
    String sourceLabel = '弹弹play',
  }) async {
    final cleanKw = keyword.trim();
    if (cleanKw.isEmpty) return const [];
    final animes = await _searchEpisodesRaw(cleanKw, episode: episode, baseUrlOverride: baseUrlOverride);
    final results = <DanmakuEpisodeCandidate>[];
    for (final anime in animes.take(6)) {
      final aTitle = anime['animeTitle']?.toString() ?? cleanKw;
      final eps = anime['episodes'];
      if (eps is! List) continue;
      for (final ep in eps.take(16)) {
        if (ep is! Map) continue;
        final epId = (ep['episodeId'] is num) ? (ep['episodeId'] as num).toInt() : 0;
        if (epId <= 0) continue;
        results.add(DanmakuEpisodeCandidate(
          source: baseUrlOverride != null && baseUrlOverride.trim().isNotEmpty ? 'custom_api' : 'dandanplay',
          sourceLabel: sourceLabel,
          episodeId: epId,
          animeTitle: aTitle,
          episodeTitle: ep['episodeTitle']?.toString() ?? '',
          customBaseUrl: baseUrlOverride,
        ));
      }
    }
    return results;
  }

  /// 根据已知 episodeId 拉取弹幕评论列表（支持自定义 LogVar/DDP 基地址）
  Future<List<DanmakuItem>> fetchCommentsByEpisodeId(int episodeId, {String? baseUrlOverride}) async {
    if (episodeId <= 0) return const [];
    final hasOverride = baseUrlOverride != null && baseUrlOverride.trim().isNotEmpty;
    final modes = hasOverride ? [false] : (isCircuitBreakerActive ? [true] : [true, false]);

    for (final isWeeblify in modes) {
      try {
        final url = buildRequestUrl(
          isWeeblify: isWeeblify,
          apiPath: '/comment/$episodeId',
          query: const {'withRelated': 'true'},
          baseUrlOverride: baseUrlOverride,
        );
        final jsonText = await AppHttpClient.instance.fetchText(url, timeoutMs: 4500, silent: true);
        if (jsonText.isEmpty) continue;

        final dynamic data = jsonDecode(jsonText);
        if (data is Map && data['comments'] is List) {
          final result = <DanmakuItem>[];
          for (final c in data['comments'] as List) {
            if (c is Map && c['p'] != null && c['m'] != null) {
              final pParts = c['p'].toString().split(',');
              final time = double.tryParse(pParts.isNotEmpty ? pParts[0] : '0') ?? 0.0;
              final mode = DanmakuItem.normalizeMode(int.tryParse(pParts.length > 1 ? pParts[1] : '1') ?? 1);
              final colorVal = int.tryParse(pParts.length > 2 ? pParts[2] : '16777215') ?? 16777215;
              final text = c['m'].toString().trim();
              if (text.isEmpty) continue;
              result.add(DanmakuItem(time: time, mode: mode, color: Color(0xFF000000 | colorVal), text: text));
            }
          }
          result.sort((a, b) => a.time.compareTo(b.time));
          if (result.isNotEmpty) return result;
        }
      } catch (e) {
        if (e.toString().contains('429')) _tripCircuitBreaker();
      }
    }
    return const [];
  }

  Future<DanmakuEpisodeCandidate?> _matchEpisodeCandidate(
    String seriesTitle,
    String epTitle, {
    String? baseUrlOverride,
  }) async {
    final candidates = DanmakuMatcherUtils.buildSearchCandidates(seriesTitle, fallbackTitle: epTitle);
    if (candidates.isEmpty) return null;
    final epNum = DanmakuMatcherUtils.extractEpisodeNumber(epTitle);
    List<Map<String, dynamic>> fallbackAnimes = const [];

    for (final cand in candidates) {
      // 策略 1: 显式带 episode 参数查询（规避长番剧 201 集截断）
      if (epNum != null) {
        final animesWithEp = await _searchEpisodesRaw(cand, episode: epNum, baseUrlOverride: baseUrlOverride);
        final exact = _findMatchingEpisode(animesWithEp, epNum);
        if (exact != null) return exact;

        // 策略 2: 复合词 "剧名 集数" 查询
        final compound = await _searchEpisodesRaw('$cand $epNum', baseUrlOverride: baseUrlOverride);
        final exactCompound = _findMatchingEpisode(compound, epNum);
        if (exactCompound != null) return exactCompound;
      }

      // 策略 3: 全剧名查询
      final fullList = await _searchEpisodesRaw(cand, baseUrlOverride: baseUrlOverride);
      if (fullList.isNotEmpty) {
        if (fallbackAnimes.isEmpty) fallbackAnimes = fullList;
        if (epNum != null) {
          final found = _findMatchingEpisode(fullList, epNum);
          if (found != null) return found;
        } else {
          final firstEp = _pickFirstOrIndexedEpisode(fullList.first, null);
          if (firstEp != null) return firstEp;
        }
      }
    }

    if (fallbackAnimes.isNotEmpty) {
      return _pickFirstOrIndexedEpisode(fallbackAnimes.first, epNum);
    }
    return null;
  }

  DanmakuEpisodeCandidate? _findMatchingEpisode(List<Map<String, dynamic>> animes, int epNum) {
    for (final anime in animes) {
      final eps = anime['episodes'];
      if (eps is! List) continue;
      for (final ep in eps) {
        if (ep is! Map) continue;
        final epTitle = ep['episodeTitle']?.toString() ?? '';
        if (DanmakuMatcherUtils.extractEpisodeNumber(epTitle) == epNum) {
          final epId = (ep['episodeId'] is num) ? (ep['episodeId'] as num).toInt() : 0;
          if (epId > 0) {
            return DanmakuEpisodeCandidate(
              source: 'dandanplay',
              sourceLabel: '弹弹play匹配',
              episodeId: epId,
              animeTitle: anime['animeTitle']?.toString() ?? '',
              episodeTitle: epTitle,
            );
          }
        }
      }
    }
    return null;
  }

  DanmakuEpisodeCandidate? _pickFirstOrIndexedEpisode(Map<String, dynamic> anime, int? epNum) {
    final eps = anime['episodes'];
    if (eps is! List || eps.isEmpty) return null;
    final idx = (epNum != null && epNum >= 1 && epNum <= eps.length) ? epNum - 1 : 0;
    final chosen = eps[idx];
    if (chosen is! Map) return null;
    final epId = (chosen['episodeId'] is num) ? (chosen['episodeId'] as num).toInt() : 0;
    if (epId <= 0) return null;
    return DanmakuEpisodeCandidate(
      source: 'dandanplay',
      sourceLabel: '弹弹play匹配',
      episodeId: epId,
      animeTitle: anime['animeTitle']?.toString() ?? '',
      episodeTitle: chosen['episodeTitle']?.toString() ?? '',
    );
  }

  Future<List<Map<String, dynamic>>> _searchEpisodesRaw(
    String anime, {
    int? episode,
    String? baseUrlOverride,
  }) async {
    final hasOverride = baseUrlOverride != null && baseUrlOverride.trim().isNotEmpty;
    final modes = hasOverride ? [false] : (isCircuitBreakerActive ? [true] : [true, false]);
    final query = <String, String>{
      'anime': anime,
      if (episode != null && episode > 0) 'episode': '$episode',
    };
    for (final isWeeblify in modes) {
      try {
        final url = buildRequestUrl(
          isWeeblify: isWeeblify,
          apiPath: '/search/episodes',
          query: query,
          baseUrlOverride: baseUrlOverride,
        );
        final jsonText = await AppHttpClient.instance.fetchText(url, timeoutMs: 5000, silent: true);
        if (jsonText.isEmpty) continue;
        final dynamic data = jsonDecode(jsonText);
        if (data is Map && data['animes'] is List && (data['animes'] as List).isNotEmpty) {
          return (data['animes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      } catch (e) {
        if (e.toString().contains('429')) _tripCircuitBreaker();
      }
    }
    return const [];
  }

  void _tripCircuitBreaker() {
    _circuitBreakerUntilMs = DateTime.now().millisecondsSinceEpoch + 60000;
  }
}
