import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../kernel/contribution_registry.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/hiker_isolate_runner.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'danmaku/bilibili_danmaku_client.dart';
import 'danmaku/danmaku_local_cache.dart';
import 'danmaku/danmaku_match_cache.dart';
import 'danmaku/danmaku_matcher_utils.dart';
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
/// - Stage 1: 本地持久化记忆缓存（含通用词脏缓存自动清洗）；
/// - Stage 2: 动态探测本地已安装海阔弹幕规则（如《dm盒子》等）；
/// - Stage 3: 弹弹play（本地文件 16MB MD5 特征库 -> 多候选剧名+集数参数级联搜索）；
/// - Stage 4: B站公开 WBI 检索 + 分集 cid 匹配 + XML 自动解压兜底。
class DanmakuPluginProvider {
  static final DanmakuPluginProvider instance = DanmakuPluginProvider._();
  DanmakuPluginProvider._();

  /// 执行本地 30 分钟缓存优先 + 五级弹幕自动识别与装载管道
  Future<DanmakuMatchResult?> loadDanmaku({
    required String videoUrl,
    required String seriesTitle,
    String episodeTitle = '',
    Map<String, dynamic>? extra,
  }) async {
    final hintSeries = (extra?['__seriesTitleHint']?.toString() ?? '').trim();
    final seriesCandidates = <String>[
      if (hintSeries.isNotEmpty) hintSeries,
      if (seriesTitle.trim().isNotEmpty && seriesTitle.trim() != hintSeries) seriesTitle.trim(),
    ];
    if (seriesCandidates.isEmpty) seriesCandidates.add('');

    // 优先读取本地 30 分钟内已缓存的弹幕正文，命中则直接秒开，绝不重复向网络拉取同一剧集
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

    // Stage 0b: 本地物理视频同目录同名 `.xml` 伴生弹幕
    final localXml = await DanmakuMatchCache.tryLoadLocalSiblingXml(videoUrl);
    if (localXml != null && localXml.items.isNotEmpty) {
      return persistAndReturn(DanmakuMatchResult(
        items: localXml.items,
        sourceLabel: '本地伴生弹幕',
        matchedTitle: localXml.fileName,
      ));
    }

    // Stage 1: 本地记忆缓存命中
    for (final s in seriesCandidates) {
      final cached = await DanmakuMatchCache.get(
        seriesTitle: s,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
      if (cached != null) {
        final cachedItems = cached.source == 'bilibili'
            ? await BilibiliDanmakuClient.instance.fetchCommentsByCid(cached.episodeId)
            : await DanmakuService.instance.fetchCommentsByEpisodeId(cached.episodeId);
        if (cachedItems.isNotEmpty) {
          return persistAndReturn(
            DanmakuMatchResult(
              items: cachedItems,
              sourceLabel: cached.source == 'bilibili' ? 'B站记忆弹幕' : '弹弹play记忆',
              matchedTitle: '${cached.animeTitle} ${cached.episodeTitle}'.trim(),
            ),
            matchedSeries: s,
          );
        }
      }
    }

    // Stage 2: 本地已安装海阔弹幕插件规则 (如《dm盒子》)
    final pluginResult = await _tryMatchFromLocalPlugin(
      videoUrl: videoUrl,
      seriesTitle: seriesCandidates.first,
      episodeTitle: episodeTitle,
    );
    if (pluginResult != null && pluginResult.items.isNotEmpty) {
      return persistAndReturn(pluginResult);
    }

    // Stage 3a: 本地物理视频 16MB MD5 特征库精准匹配
    if (DanmakuMatcherUtils.isLocalFilePath(videoUrl)) {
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
              sourceLabel: hashCandidate.sourceLabel,
              matchedTitle: '${hashCandidate.animeTitle} ${hashCandidate.episodeTitle}'.trim(),
            ));
          }
        }
      }
    }

    // Stage 3b: 弹弹play Weeblify 镜像 / 官方双擎多候选剧名+集数搜索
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
            sourceLabel: ddpMatched.candidate.sourceLabel,
            matchedTitle: '${ddpMatched.candidate.animeTitle} ${ddpMatched.candidate.episodeTitle}'.trim(),
          ),
          matchedSeries: s,
        );
      }
    }

    // Stage 4: B站公开 WBI 零配置兜底匹配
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
            sourceLabel: biliMatched.candidate.sourceLabel,
            matchedTitle: '${biliMatched.candidate.animeTitle} ${biliMatched.candidate.episodeTitle}'.trim(),
          ),
          matchedSeries: s,
        );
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
        : await DanmakuService.instance.fetchCommentsByEpisodeId(candidate.episodeId);
    if (items.isEmpty) return null;
    await _saveCache(seriesTitle, episodeTitle, videoUrl, candidate);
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
    if (danmakuTarget == null || danmakuTarget.isEmpty) {
      final match = RegExp(r'[;#]danma?ku=([^;#&]+)', caseSensitive: false).firstMatch(videoUrl);
      if (match != null) {
        danmakuTarget = Uri.decodeComponent(match.group(1) ?? '');
      }
    }
    if (danmakuTarget == null || danmakuTarget.trim().isEmpty) return null;
    return _loadDanmakuFromPath(danmakuTarget.trim(), label: '源站自带');
  }

  Future<DanmakuMatchResult?> _tryMatchFromLocalPlugin({
    required String videoUrl,
    required String seriesTitle,
    required String episodeTitle,
  }) async {
    final contributed = ContributionRegistry.instance.providers.listByRole('danmaku-provider');
    for (final p in contributed) {
      if (p.customInvoker == null) continue;
      try {
        final raw = await p.customInvoker!({
          'videoUrl': videoUrl,
          'seriesTitle': seriesTitle,
          'episodeTitle': episodeTitle,
        }).timeout(const Duration(seconds: 4));
        if (raw is DanmakuMatchResult && raw.items.isNotEmpty) return raw;
        if (raw is String && raw.trim().isNotEmpty) {
          final loaded = await _loadDanmakuFromPath(raw.trim(), label: p.description.isNotEmpty ? p.description : p.providerId);
          if (loaded != null && loaded.items.isNotEmpty) return loaded;
        }
      } catch (_) {}
    }

    try {
      final rules = await AppDatabase.instance.getAllRules();
      HikerRule? dmRule;
      for (final r in rules) {
        final t = r.title.toLowerCase();
        if (t.contains('dm盒子') || t.contains('弹幕') || t.contains('danmaku')) {
          dmRule = r;
          break;
        }
      }
      if (dmRule == null) return null;

      final cleanUrl = HikerActionParser.extractUrlAndHeaders(videoUrl).url;
      if (cleanUrl.isEmpty) return null;

      final script = '''
        (function() {
          try {
            var mod = \$.require(${jsonEncode('hiker://page/videoDm.js?rule=${dmRule.title}')});
            if (mod && typeof mod.getFor === 'function') {
              return mod.getFor(${jsonEncode(cleanUrl)}, [${jsonEncode(cleanUrl)}], [${jsonEncode(episodeTitle)}], {});
            }
          } catch(e) {
            log('调用弹幕规则异常: ' + e);
          }
          return null;
        })()
      ''';

      final items = await HikerIsolateRunner.execute(
        rule: dmRule,
        currentUrl: dmRule.url,
        codeToExecute: script,
        timeout: const Duration(seconds: 4),
      );

      for (final it in items) {
        final itemUrl = it.url ?? '';
        final target = itemUrl.isNotEmpty ? itemUrl : (it.extra['danmaku']?.toString() ?? '');
        if (target.isNotEmpty) {
          final res = await _loadDanmakuFromPath(target, label: '${dmRule.title} 匹配');
          if (res != null) return res;
        }
      }
    } catch (e) {
      debugPrint('[DanmakuPluginProvider] 本地弹幕插件匹配异常 (静默降级): $e');
    }
    return null;
  }

  Future<DanmakuMatchResult?> _loadDanmakuFromPath(String pathStr, {required String label}) async {
    try {
      String content = '';
      if (pathStr.startsWith('http://') || pathStr.startsWith('https://')) {
        content = await AppHttpClient.instance.fetchText(pathStr, timeoutMs: 4000, silent: true);
      } else if (pathStr.startsWith('hiker://files/')) {
        final file = EngineFileSystemBridge.resolveReadableHikerFile(pathStr) ??
            EngineFileSystemBridge.resolveHikerFile(pathStr);
        if (file != null && await file.exists()) content = await file.readAsString();
      } else if (DanmakuMatcherUtils.isLocalFilePath(pathStr)) {
        final file = File(DanmakuMatcherUtils.normalizeLocalPath(pathStr));
        if (await file.exists()) content = await file.readAsString();
      }

      if (content.isEmpty) return null;
      if (content.contains('<d')) {
        final items = DanmakuItem.parseXmlDanmaku(content)..sort((a, b) => a.time.compareTo(b.time));
        if (items.isNotEmpty) return DanmakuMatchResult(items: items, sourceLabel: label);
      }
      if (content.trimLeft().startsWith('[')) {
        final dynamic decoded = jsonDecode(content);
        if (decoded is List) {
          final items = decoded.whereType<List>().map(DanmakuItem.fromDdpList).toList()
            ..sort((a, b) => a.time.compareTo(b.time));
          if (items.isNotEmpty) return DanmakuMatchResult(items: items, sourceLabel: label);
        }
      }
    } catch (_) {}
    return null;
  }
}
