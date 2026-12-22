import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import '../m3u8_cleaner_service.dart';
import 'h264_sps_parser.dart';

typedef SegmentHeadFetcher = Future<Uint8List?> Function(String url);
typedef HlsAdSeamPoint = ({double atSec, List<String> segmentUrls});

/// 同域名隐式插播广告双层探测辅助器（严格零第三方内置站点规则）
///
/// 1. 零开销命名模式偏离分析（检测连续数字/定长哈希分片序列中混入的异构命名短块）；
/// 2. 有界并发 TS 包头探针（PAT/PMT + H.264 SPS 分辨率 + PTS 归零三重指纹，超时保守放行不误杀）；
/// 3. 单飞去重 + 0ms LRU 缓存 + 接缝分片预取计划，支持播放前/起播时提前预判与无缝缝合。
class HlsAdProbeHelper {
  HlsAdProbeHelper._();

  static const Duration defaultProbeBudget = Duration(milliseconds: 2200);
  static const int maxCandidateProbes = 6;
  static const int maxHomogeneousProbes = 12;
  static const int _maxAnomalyFallbackProbes = 4;
  static const int _maxProbeConcurrency = 5;
  static const int _maxResultCacheEntries = 24;
  static final LinkedHashMap<String, String> _cleanedCache = LinkedHashMap();
  static final LinkedHashMap<String, List<HlsAdSeamPoint>> _seamPlans = LinkedHashMap();
  static final LinkedHashMap<String, String> _masterToVariant = LinkedHashMap();
  static final Map<String, Future<String>> _inFlightProbes = {};

  /// 清理已缓存的无缝清洗结果与接缝计划（测试或强制刷新时调用）
  static void clearCache() {
    _cleanedCache.clear();
    _seamPlans.clear();
    _masterToVariant.clear();
    _inFlightProbes.clear();
  }

  /// 记录 Master Playlist 到实际选中子清单的映射，便于按主 URL 检索接缝预取计划
  static void recordMasterVariant(String masterUrl, String variantUrl) {
    final m = masterUrl.trim();
    final v = variantUrl.trim();
    if (m.isEmpty || v.isEmpty || m == v) return;
    _masterToVariant.remove(m);
    _masterToVariant[m] = v;
    while (_masterToVariant.length > _maxResultCacheEntries) {
      _masterToVariant.remove(_masterToVariant.keys.first);
    }
  }

  /// 读取某清单（或 Master 对应子清单）已识别的中插广告接缝分片计划
  static List<HlsAdSeamPoint> getSeamPlan(String url) {
    final clean = url.trim();
    if (clean.isEmpty) return const [];
    final direct = _seamPlans[clean];
    if (direct != null) return direct;
    final mapped = _masterToVariant[clean];
    if (mapped != null) return _seamPlans[mapped] ?? const [];
    return const [];
  }

  static String namingPatternOf(String url) {
    final clean = url.split('?').first.split('#').first;
    final lastSlash = clean.lastIndexOf('/');
    final fileName = lastSlash >= 0 ? clean.substring(lastSlash + 1) : clean;
    return fileName
        .replaceAll(RegExp(r'[0-9a-fA-F]{8,}'), '<H>')
        .replaceAll(RegExp(r'\d+'), '<D>');
  }

  /// 从 MPEG-TS 前几 KB 数据解析首个 `PMT` 的 `(streamTypes, elementaryPids)` 指纹；无法解析返回 null
  static ({Set<int> streamTypes, Set<int> pids})? parseTsCodecFingerprint(Uint8List bytes) =>
      H264SpsParser.parseTsCodecFingerprint(bytes);

  /// 解析 MPEG-TS 复合指纹（`PAT/PMT` 流编码 + H.264 视频 PID SPS 分辨率 `width × height` + 首个视频 PTS）
  static ({Set<int> streamTypes, Set<int> pids, int? width, int? height, double? firstPts})? parseTsMediaFingerprint(
    Uint8List bytes,
  ) =>
      H264SpsParser.parseTsMediaFingerprint(bytes);

  static bool _isDifferentMedia(
    ({Set<int> streamTypes, Set<int> pids, int? width, int? height, double? firstPts}) main,
    ({Set<int> streamTypes, Set<int> pids, int? width, int? height, double? firstPts}) cand, {
    double? blockStartSec,
  }) {
    if (!_setEquals(cand.streamTypes, main.streamTypes) || !_setEquals(cand.pids, main.pids)) return true;
    if (main.width != null && main.height != null && cand.width != null && cand.height != null) {
      if (cand.width != main.width || cand.height != main.height) return true;
    }
    // 同参数伪装广告铁证：正片已推进至 >30s，但该短块自身视频 PTS 重新归零至 <5s
    if (blockStartSec != null && blockStartSec > 30.0 && cand.firstPts != null && cand.firstPts! < 5.0) {
      return true;
    }
    return false;
  }

  /// 对 M3U8 先执行同步结构清洗，再对同域疑似异构命名短块或高频假断层整数时长块触发有界 TS 指纹探针剔除
  static Future<String> cleanWithImplicitAdProbe(
    String baseUrl,
    String rawContent, {
    SegmentHeadFetcher? fetchHead,
    Duration probeBudget = defaultProbeBudget,
  }) {
    final cacheKey = '$baseUrl|${rawContent.length}|${rawContent.hashCode}';
    final cachedHit = _cleanedCache.remove(cacheKey);
    if (cachedHit != null) {
      _cleanedCache[cacheKey] = cachedHit;
      return Future.value(cachedHit);
    }
    final existing = _inFlightProbes[cacheKey];
    if (existing != null) return existing;
    final job = _runCleanWithProbe(cacheKey, baseUrl, rawContent, fetchHead: fetchHead, probeBudget: probeBudget);
    _inFlightProbes[cacheKey] = job;
    return job.whenComplete(() {
      if (identical(_inFlightProbes[cacheKey], job)) _inFlightProbes.remove(cacheKey);
    });
  }

  static Future<String> _runCleanWithProbe(
    String cacheKey,
    String baseUrl,
    String rawContent, {
    SegmentHeadFetcher? fetchHead,
    Duration probeBudget = defaultProbeBudget,
  }) async {
    final cleaned = M3u8CleanerService.instance.fixM3u8(baseUrl, rawContent);
    if (fetchHead == null || !cleaned.contains('#EXTM3U') || cleaned.contains('#EXT-X-STREAM-INF')) {
      return cleaned;
    }

    final parsed = _splitSimpleBlocks(cleaned);
    if (parsed.blocks.length < 2) return cleaned;

    // 找出总时长最长的主干分块及其主导命名模式
    var mainIdx = 0;
    for (var i = 1; i < parsed.blocks.length; i++) {
      if (parsed.blocks[i].duration > parsed.blocks[mainIdx].duration) mainIdx = i;
    }
    final mainBlock = parsed.blocks[mainIdx];
    if (mainBlock.segs.length < 3 || mainBlock.duration < 10) return cleaned;

    final patternCounts = <String, int>{};
    for (final s in mainBlock.segs) {
      final pat = namingPatternOf(s);
      patternCounts[pat] = (patternCounts[pat] ?? 0) + 1;
    }
    final dominant = patternCounts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (dominant.value < mainBlock.segs.length * 0.6) return cleaned;

    final suspicious = <int>[];
    for (var i = 0; i < parsed.blocks.length; i++) {
      if (i == mainIdx) continue;
      final b = parsed.blocks[i];
      if (b.segs.isEmpty || b.segs.length > 25 || b.duration > 60) continue;
      if (!b.segs.any((s) => namingPatternOf(s) == dominant.key)) suspicious.add(i);
    }

    final isHomogeneousMode = suspicious.isEmpty;
    final candidates = <int>[];
    if (!isHomogeneousMode) {
      candidates.addAll(suspicious.take(maxCandidateProbes));
    } else if (parsed.blocks.length >= 4) {
      // 同名同目录高频假断层流：优先抽样含多段整秒 #EXTINF 的短块；再对小数时长但片长/均匀度异常的短块补少量兜底探测
      final intRanked = <({int idx, int intDurHits})>[];
      final anomalyRanked = <({int idx, int score})>[];
      final medianDur = _median(parsed.blocks.where((b) => b.duration > 0).map((b) => b.duration).toList());
      final allSegDurs = parsed.blocks.expand((b) => b.segDurs).where((d) => d > 0).toList();
      final medianSegDur = _median(allSegDurs);
      for (var i = 0; i < parsed.blocks.length; i++) {
        if (i == mainIdx) continue;
        final b = parsed.blocks[i];
        if (b.segs.isEmpty || b.segs.length > 25 || b.duration > 60) continue;
        if (b.intDurCount >= 2) {
          intRanked.add((idx: i, intDurHits: b.intDurCount));
          continue;
        }
        final score = _anomalyScore(b, medianDur: medianDur, medianSegDur: medianSegDur);
        if (score >= 2) anomalyRanked.add((idx: i, score: score));
      }
      intRanked.sort((a, b) => b.intDurHits.compareTo(a.intDurHits));
      candidates.addAll(intRanked.take(maxHomogeneousProbes).map((r) => r.idx));
      if (anomalyRanked.isNotEmpty) {
        anomalyRanked.sort((a, b) => b.score.compareTo(a.score));
        candidates.addAll(anomalyRanked.take(_maxAnomalyFallbackProbes).map((r) => r.idx));
      }
    }
    if (candidates.isEmpty) return cleaned;

    final urlsToProbe = <String>[mainBlock.segs.first, for (final idx in candidates) parsed.blocks[idx].segs.first];
    final heads = await _probeAllBounded(fetchHead, urlsToProbe, probeBudget);

    final mainFp = heads.isNotEmpty && heads[0] != null ? parseTsMediaFingerprint(heads[0]!) : null;
    if (mainFp == null) {
      debugPrint('[HlsAdProbe] main 探针为空/无法解析 (blocks=${parsed.blocks.length}, cands=${candidates.length})');
      return cleaned;
    }

    final adBlocks = <int>{};
    final probedFpByBlock = <int, ({Set<int> streamTypes, Set<int> pids, int? width, int? height, double? firstPts})>{mainIdx: mainFp};
    var timedOut = 0;
    for (var ci = 0; ci < candidates.length; ci++) {
      final bHead = heads[ci + 1];
      if (bHead == null) {
        timedOut++;
        continue; // 超时保守放行
      }
      final fp = parseTsMediaFingerprint(bHead);
      if (fp != null) probedFpByBlock[candidates[ci]] = fp;
      final blkStart = parsed.blocks[candidates[ci]].startSec;
      if (fp != null && _isDifferentMedia(mainFp, fp, blockStartSec: isHomogeneousMode ? blkStart : null)) {
        adBlocks.add(candidates[ci]);
      }
    }

    // 即使有无关候选块超时，只要剔除广告后的接缝目标块编码/分辨率与正片一致，仍可安全启用无缝缝合
    var seamlessHomog = isHomogeneousMode && mainFp.width != null && mainFp.height != null;
    if (seamlessHomog && adBlocks.isNotEmpty && timedOut > 0) {
      final seamTargets = <int>{};
      for (final adIdx in adBlocks) {
        var next = adIdx + 1;
        while (next < parsed.blocks.length && adBlocks.contains(next)) {
          next++;
        }
        if (next < parsed.blocks.length && parsed.blocks[next].segs.isNotEmpty && !probedFpByBlock.containsKey(next)) {
          seamTargets.add(next);
        }
      }
      if (seamTargets.isNotEmpty) {
        final seamList = seamTargets.toList();
        final seamHeads = await _probeAllBounded(
          fetchHead,
          seamList.map((i) => parsed.blocks[i].segs.first).toList(),
          const Duration(milliseconds: 1200),
        );
        for (var i = 0; i < seamList.length; i++) {
          final h = seamHeads[i];
          final fp = h != null ? parseTsMediaFingerprint(h) : null;
          if (fp == null || _isDifferentMedia(mainFp, fp)) {
            seamlessHomog = false;
            break;
          }
          probedFpByBlock[seamList[i]] = fp;
        }
      }
    }

    final adAtLabels = <String>[];
    final seams = <HlsAdSeamPoint>[];
    var keptCursor = 0.0;
    for (var i = 0; i < parsed.blocks.length; i++) {
      if (adBlocks.contains(i)) {
        adAtLabels.add('${keptCursor.toStringAsFixed(1)}s');
        var next = i + 1;
        while (next < parsed.blocks.length && adBlocks.contains(next)) {
          next++;
        }
        if (next < parsed.blocks.length && parsed.blocks[next].segs.isNotEmpty) {
          seams.add((atSec: keptCursor, segmentUrls: parsed.blocks[next].segs.take(2).toList()));
        }
      } else {
        keptCursor += parsed.blocks[i].duration;
      }
    }

    debugPrint(
      '[HlsAdProbe] mode=${isHomogeneousMode ? 'homog' : 'naming'} blocks=${parsed.blocks.length} '
      'cands=${candidates.length} main=${mainFp.width}x${mainFp.height} removed=${adBlocks.length} '
      'timedOut=$timedOut seamless=${adBlocks.isNotEmpty && seamlessHomog} adAt=$adAtLabels',
    );
    if (adBlocks.isEmpty) {
      if (timedOut == 0) _rememberCleaned(cacheKey, cleaned);
      return cleaned;
    }

    _rememberSeamPlan(baseUrl, seams);
    final out = <String>[...parsed.headers];
    var needDisc = false;
    var hasAny = false;
    for (var i = 0; i < parsed.blocks.length; i++) {
      if (adBlocks.contains(i)) {
        needDisc = !seamlessHomog;
        continue;
      }
      final blkLines = parsed.blocks[i].lines;
      if (seamlessHomog) {
        // 同参数无缝缝合：移除假断层/广告接缝 DISCONTINUITY，避免 mpv 刷新解码管线与重置 PTS
        for (final line in blkLines) {
          if (line == '#EXT-X-DISCONTINUITY') continue;
          out.add(line);
        }
      } else {
        if (needDisc && hasAny && !blkLines.first.startsWith('#EXT-X-DISCONTINUITY')) {
          out.add('#EXT-X-DISCONTINUITY');
        }
        out.addAll(blkLines);
      }
      needDisc = false;
      hasAny = true;
    }
    if (parsed.hasEndlist) out.add('#EXT-X-ENDLIST');
    final result = out.join('\n');
    if (timedOut == 0 || seamlessHomog) _rememberCleaned(cacheKey, result);
    return result;
  }

  static void _rememberCleaned(String key, String value) {
    _cleanedCache.remove(key);
    _cleanedCache[key] = value;
    while (_cleanedCache.length > _maxResultCacheEntries) {
      _cleanedCache.remove(_cleanedCache.keys.first);
    }
  }

  static void _rememberSeamPlan(String baseUrl, List<HlsAdSeamPoint> seams) {
    _seamPlans.remove(baseUrl);
    _seamPlans[baseUrl] = seams;
    while (_seamPlans.length > _maxResultCacheEntries) {
      _seamPlans.remove(_seamPlans.keys.first);
    }
  }

  static Future<List<Uint8List?>> _probeAllBounded(
    SegmentHeadFetcher fetchHead,
    List<String> urls,
    Duration budget,
  ) async {
    final results = List<Uint8List?>.filled(urls.length, null);
    if (urls.isEmpty) return results;
    final deadline = DateTime.now().add(budget);
    var nextIdx = 0;
    final workers = math.min(_maxProbeConcurrency, urls.length);
    await Future.wait(List.generate(workers, (_) async {
      while (true) {
        final idx = nextIdx++;
        if (idx >= urls.length) break;
        final remain = deadline.difference(DateTime.now());
        if (remain <= Duration.zero) break;
        results[idx] = await _probeOne(fetchHead, urls[idx], remain);
      }
    }));
    return results;
  }

  static Future<Uint8List?> _probeOne(SegmentHeadFetcher fetchHead, String url, Duration budget) async {
    try {
      return await Future.any<Uint8List?>([
        fetchHead(url).then<Uint8List?>((v) => v),
        Future<Uint8List?>.delayed(budget, () => null),
      ]);
    } catch (_) {
      return null;
    }
  }

  static bool _setEquals(Set<int> a, Set<int> b) => a.length == b.length && a.containsAll(b);

  static double _median(List<double> values) {
    if (values.isEmpty) return 0;
    final sorted = List<double>.of(values)..sort();
    final mid = sorted.length >> 1;
    return sorted.length.isOdd ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0;
  }

  static int _anomalyScore(
    ({List<String> lines, List<String> segs, List<double> segDurs, double duration, double startSec, int intDurCount}) b, {
    required double medianDur,
    required double medianSegDur,
  }) {
    var score = 0;
    if (b.intDurCount == 1 && b.segs.length >= 2) score += 1;
    if (b.segDurs.length >= 3) {
      final minD = b.segDurs.reduce(math.min);
      final maxD = b.segDurs.reduce(math.max);
      if (maxD - minD <= 0.15) score += 3; // 极均匀切片（重编码广告片常见特征）
    }
    if (medianDur >= 10.0 && (b.duration - medianDur).abs() >= medianDur * 0.28) score += 2;
    if (b.segs.length >= 2 && medianSegDur > 0) {
      final avgSeg = b.duration / b.segs.length;
      if ((avgSeg - medianSegDur).abs() >= 1.2) score += 2;
    }
    return score;
  }

  static ({
    List<String> headers,
    List<({List<String> lines, List<String> segs, List<double> segDurs, double duration, double startSec, int intDurCount})> blocks,
    bool hasEndlist,
  }) _splitSimpleBlocks(String text) {
    final headers = <String>[];
    final blocks = <({List<String> lines, List<String> segs, List<double> segDurs, double duration, double startSec, int intDurCount})>[];
    var hasEndlist = false;
    var sawBody = false;
    var curLines = <String>[];
    var curSegs = <String>[];
    var curSegDurs = <double>[];
    var curDur = 0.0;
    var curStart = 0.0;
    var totalCursor = 0.0;
    var curIntDurs = 0;
    var pendingDur = 0.0;

    void flush() {
      if (curLines.isNotEmpty) {
        blocks.add((lines: curLines, segs: curSegs, segDurs: curSegDurs, duration: curDur, startSec: curStart, intDurCount: curIntDurs));
        curLines = [];
        curSegs = [];
        curSegDurs = [];
        curDur = 0;
        curStart = totalCursor;
        curIntDurs = 0;
      }
    }

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == '#EXT-X-ENDLIST') {
        hasEndlist = true;
        continue;
      }
      if (line == '#EXT-X-DISCONTINUITY') {
        sawBody = true;
        flush();
        curLines.add(line);
        continue;
      }
      if (!sawBody && line.startsWith('#') && !line.startsWith('#EXTINF:') && !line.startsWith('#EXT-X-KEY:')) {
        headers.add(line);
        continue;
      }
      sawBody = true;
      curLines.add(line);
      if (line.startsWith('#EXTINF:')) {
        pendingDur = double.tryParse(line.substring(8).split(',').first.trim()) ?? 0;
      } else if (!line.startsWith('#')) {
        curSegs.add(line);
        curSegDurs.add(pendingDur);
        curDur += pendingDur;
        totalCursor += pendingDur;
        if (pendingDur >= 1.0 && (pendingDur - pendingDur.round()).abs() < 0.005) curIntDurs++;
        pendingDur = 0;
      }
    }
    flush();
    return (headers: headers, blocks: blocks, hasEndlist: hasEndlist);
  }
}
