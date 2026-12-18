import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../m3u8_cleaner_service.dart';

typedef SegmentHeadFetcher = Future<Uint8List?> Function(String url);

/// 同域名隐式插播广告双层探测辅助器（严格零第三方内置站点规则）
///
/// 1. 零开销命名模式偏离分析（检测连续数字/定长哈希分片序列中混入的异构命名短块）；
/// 2. 有界并发 TS 包头探针（<= 800ms 预算解析 `PAT/PMT` 流编码指纹，超时保守放行不误杀）。
class HlsAdProbeHelper {
  HlsAdProbeHelper._();

  static const Duration defaultProbeBudget = Duration(milliseconds: 800);
  static const int maxCandidateProbes = 2;

  static String namingPatternOf(String url) {
    final clean = url.split('?').first.split('#').first;
    final lastSlash = clean.lastIndexOf('/');
    final fileName = lastSlash >= 0 ? clean.substring(lastSlash + 1) : clean;
    return fileName
        .replaceAll(RegExp(r'[0-9a-fA-F]{8,}'), '<H>')
        .replaceAll(RegExp(r'\d+'), '<D>');
  }

  /// 从 MPEG-TS 前几 KB 数据解析首个 `PMT` 的 `(streamTypes, elementaryPids)` 指纹；无法解析返回 null
  static ({Set<int> streamTypes, Set<int> pids})? parseTsCodecFingerprint(Uint8List bytes) {
    if (bytes.length < 188) return null;
    int sync = -1;
    final limit = math.min(bytes.length - 188, 2048);
    for (var i = 0; i <= limit; i++) {
      if (bytes[i] == 0x47 && (i + 188 >= bytes.length || bytes[i + 188] == 0x47)) {
        sync = i;
        break;
      }
    }
    if (sync < 0) return null;

    int? pmtPid;
    final packets = <Uint8List>[];
    for (var off = sync; off + 188 <= bytes.length; off += 188) {
      if (bytes[off] != 0x47) continue;
      final pkt = Uint8List.sublistView(bytes, off, off + 188);
      packets.add(pkt);
      final pid = ((pkt[1] & 0x1F) << 8) | pkt[2];
      if (pid == 0 && pmtPid == null) {
        pmtPid = _extractPmtPidFromPat(pkt);
      }
    }

    if (pmtPid != null) {
      for (final pkt in packets) {
        final pid = ((pkt[1] & 0x1F) << 8) | pkt[2];
        if (pid == pmtPid) {
          final parsed = _extractStreamsFromPmt(pkt);
          if (parsed != null && parsed.streamTypes.isNotEmpty) return parsed;
        }
      }
    }
    return null;
  }

  static int? _extractPmtPidFromPat(Uint8List pkt) {
    final payloadStart = _payloadStartOffset(pkt);
    if (payloadStart == null || payloadStart + 12 >= 188) return null;
    final ptr = pkt[payloadStart];
    final sec = payloadStart + 1 + ptr;
    if (sec + 12 >= 188 || pkt[sec] != 0x00) return null;
    final secLen = ((pkt[sec + 1] & 0x0F) << 8) | pkt[sec + 2];
    final end = math.min(188, sec + 3 + secLen - 4);
    for (var p = sec + 8; p + 4 <= end; p += 4) {
      final progNum = (pkt[p] << 8) | pkt[p + 1];
      final pid = ((pkt[p + 2] & 0x1F) << 8) | pkt[p + 3];
      if (progNum != 0 && pid > 0) return pid;
    }
    return null;
  }

  static ({Set<int> streamTypes, Set<int> pids})? _extractStreamsFromPmt(Uint8List pkt) {
    final payloadStart = _payloadStartOffset(pkt);
    if (payloadStart == null || payloadStart + 14 >= 188) return null;
    final ptr = pkt[payloadStart];
    final sec = payloadStart + 1 + ptr;
    if (sec + 12 >= 188 || pkt[sec] != 0x02) return null;
    final secLen = ((pkt[sec + 1] & 0x0F) << 8) | pkt[sec + 2];
    final end = math.min(188, sec + 3 + secLen - 4);
    if (sec + 12 > end) return null;
    final progInfoLen = ((pkt[sec + 10] & 0x0F) << 8) | pkt[sec + 11];
    var p = sec + 12 + progInfoLen;
    final types = <int>{};
    final pids = <int>{};
    while (p + 5 <= end) {
      final st = pkt[p];
      final ep = ((pkt[p + 1] & 0x1F) << 8) | pkt[p + 2];
      final esInfoLen = ((pkt[p + 3] & 0x0F) << 8) | pkt[p + 4];
      types.add(st);
      pids.add(ep);
      p += 5 + esInfoLen;
    }
    return (streamTypes: types, pids: pids);
  }

  static int? _payloadStartOffset(Uint8List pkt) {
    if ((pkt[1] & 0x40) == 0) return null; // PUSI 必须置位
    final afc = (pkt[3] >> 4) & 0x03;
    if (afc == 1) return 4;
    if (afc == 3) {
      final afLen = pkt[4];
      final start = 5 + afLen;
      return start < 188 ? start : null;
    }
    return null;
  }

  /// 对 M3U8 先执行同步结构清洗，再对同域疑似异构命名短块触发有界 TS 头探针剔除
  static Future<String> cleanWithImplicitAdProbe(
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
    if (mainBlock.segs.length < 6) return cleaned;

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
      final matchesMainPattern = b.segs.any((s) => namingPatternOf(s) == dominant.key);
      if (!matchesMainPattern) suspicious.add(i);
    }
    if (suspicious.isEmpty) return cleaned;

    final candidates = suspicious.take(maxCandidateProbes).toList();
    final urlsToProbe = <String>[mainBlock.segs.first, for (final idx in candidates) parsed.blocks[idx].segs.first];
    final heads = await Future.any<List<Uint8List?>>([
      Future.wait<Uint8List?>(urlsToProbe.map((u) => _probeOne(fetchHead, u, probeBudget))),
      Future<List<Uint8List?>>.delayed(probeBudget, () => List<Uint8List?>.filled(urlsToProbe.length, null)),
    ]);

    final mainFp = heads.isNotEmpty && heads[0] != null ? parseTsCodecFingerprint(heads[0]!) : null;
    if (mainFp == null) return cleaned;

    final adBlocks = <int>{};
    for (var ci = 0; ci < candidates.length; ci++) {
      final bHead = heads[ci + 1];
      if (bHead == null) continue; // 超时保守放行
      final fp = parseTsCodecFingerprint(bHead);
      if (fp != null && (!_setEquals(fp.streamTypes, mainFp.streamTypes) || !_setEquals(fp.pids, mainFp.pids))) {
        adBlocks.add(candidates[ci]);
      }
    }
    if (adBlocks.isEmpty) return cleaned;

    final out = <String>[...parsed.headers];
    var needDisc = false;
    var hasAny = false;
    for (var i = 0; i < parsed.blocks.length; i++) {
      if (adBlocks.contains(i)) {
        needDisc = true;
        continue;
      }
      if (needDisc && hasAny && !parsed.blocks[i].lines.first.startsWith('#EXT-X-DISCONTINUITY')) {
        out.add('#EXT-X-DISCONTINUITY');
      }
      out.addAll(parsed.blocks[i].lines);
      needDisc = false;
      hasAny = true;
    }
    if (parsed.hasEndlist) out.add('#EXT-X-ENDLIST');
    return out.join('\n');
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

  static ({List<String> headers, List<({List<String> lines, List<String> segs, double duration})> blocks, bool hasEndlist})
      _splitSimpleBlocks(String text) {
    final headers = <String>[];
    final blocks = <({List<String> lines, List<String> segs, double duration})>[];
    var hasEndlist = false;
    var sawBody = false;
    var curLines = <String>[];
    var curSegs = <String>[];
    var curDur = 0.0;
    var pendingDur = 0.0;

    void flush() {
      if (curLines.isNotEmpty) {
        blocks.add((lines: curLines, segs: curSegs, duration: curDur));
        curLines = [];
        curSegs = [];
        curDur = 0;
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
        curDur += pendingDur;
        pendingDur = 0;
      }
    }
    flush();
    return (headers: headers, blocks: blocks, hasEndlist: hasEndlist);
  }
}
