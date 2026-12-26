import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'local_media_proxy_service.dart';

/// 用户/规则自定义 M3U8 去广告规则（对标海阔 M3u8ClearAdRule，默认无内置三方站点规则）
class M3u8ClearAdRule {
  final String name;
  final List<String> hosts;
  final List<String> regex;

  const M3u8ClearAdRule({
    this.name = '',
    this.hosts = const [],
    this.regex = const [],
  });
}

class _PlaylistBlock {
  final bool discBefore;
  bool discAfter = false;
  bool explicitAdCue = false;
  bool isExplicitAdPath = false;
  final List<String> lines = [];
  int segmentCount = 0;
  double totalDuration = 0;
  final Set<String> encMethods = {};
  final Set<String> keyDomains = {};
  final Set<String> hosts = {};
  final Set<String> rootDomains = {};
  final Set<String> dirPrefixes = {};
  _PlaylistBlock({required this.discBefore, this.explicitAdCue = false});
}

class _PlaylistMainContext {
  final double maxDur;
  final double totalDuration;
  final String mainHost;
  final String mainDomain;
  final String mainKeyDomain;
  final String mainDirPrefix;
  final bool mainEncrypted;
  final bool hasLongMain;
  final bool highDiscDensity;
  const _PlaylistMainContext({
    required this.maxDur,
    required this.totalDuration,
    required this.mainHost,
    required this.mainDomain,
    required this.mainKeyDomain,
    required this.mainDirPrefix,
    required this.mainEncrypted,
    required this.hasLongMain,
    required this.highDiscDensity,
  });
}

/// 海阔视界 M3U8 清洗、相对路径修复、中插广告剔除与断层自愈引擎
class M3u8CleanerService {
  M3u8CleanerService._();
  static final M3u8CleanerService instance = M3u8CleanerService._();

  static const int _maxEntries = 32;
  final LinkedHashMap<String, String> _cachedPlaylists = LinkedHashMap();
  final List<M3u8ClearAdRule> _userAdRules = [];

  void clear() => _cachedPlaylists.clear();
  void setUserAdRules(List<M3u8ClearAdRule> rules) {
    _userAdRules..clear()..addAll(rules);
  }
  List<M3u8ClearAdRule> get userAdRules => List.unmodifiable(_userAdRules);

  /// 修复 M3U8 相对路径、绝对化 #EXT-X-KEY/MAP URI，剔除结构化/规则匹配的中插广告切片并补齐断层 DISCONTINUITY
  String fixM3u8(
    String baseUrl,
    String content, {
    List<String> adRegexes = const [],
    List<M3u8ClearAdRule>? clearAdRules,
    bool stripDiscontinuityAds = true,
  }) {
    if (content.trim().isEmpty) return content;
    final cleanBase = baseUrl.split('#').first.split(';').first.trim();
    final baseUri = Uri.tryParse(cleanBase);
    if (content.contains('#EXT-X-STREAM-INF')) {
      return _normalizeOnly(content, baseUri);
    }

    final compiled = _compileRulePatterns(
      content,
      baseUri?.host.toLowerCase() ?? '',
      clearAdRules ?? _userAdRules,
      adRegexes,
    );
    final parsed = _splitIntoBlocks(compiled.text, baseUri);
    if (parsed.blocks.isEmpty) return compiled.text;

    final ctx = _analyzeMainContext(parsed.blocks);
    final kept = <_PlaylistBlock>[];
    for (var i = 0; i < parsed.blocks.length; i++) {
      final blk = parsed.blocks[i];
      if ((stripDiscontinuityAds || compiled.durationPrefixes.isNotEmpty) &&
          parsed.blocks.length >= 2 &&
          _isAdBlock(i, parsed.blocks, ctx, compiled.durationPrefixes)) {
        continue;
      }
      if (compiled.segRegexes.isNotEmpty) {
        final cleaned = _stripMatchedSegments(blk.lines, compiled.segRegexes);
        blk.lines..clear()..addAll(cleaned);
      }
      if (blk.lines.any((l) => !l.startsWith('#'))) {
        kept.add(blk);
      }
    }
    if (kept.isEmpty) return _normalizeOnly(content, baseUri);
    return _rebuildAndRepair(parsed.headers, kept, parsed.hasEndlist, preserveOriginalDisc: kept.length == parsed.blocks.length);
  }

  String _normalizeOnly(String content, Uri? baseUri) {
    final out = <String>[];
    for (final raw in const LineSplitter().convert(content)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP')) {
        out.add(_absolutizeTagUri(line, baseUri));
      } else if (line.startsWith('#')) {
        out.add(line);
      } else {
        out.add(_resolveSegmentUri(line, baseUri));
      }
    }
    return out.join('\n');
  }

  ({String text, List<RegExp> segRegexes, List<String> durationPrefixes}) _compileRulePatterns(
    String content,
    String manifestHost,
    List<M3u8ClearAdRule> rules,
    List<String> adRegexes,
  ) {
    final segRegexes = <RegExp>[];
    final durationPrefixes = <String>[];
    for (final raw in adRegexes) {
      if (raw.trim().isEmpty) continue;
      try { segRegexes.add(RegExp(raw.trim(), caseSensitive: false)); } catch (_) {}
    }
    var updated = content;
    for (final rule in rules) {
      final hostMatch = rule.hosts.isEmpty ||
          rule.hosts.any((h) {
            final p = h.trim().toLowerCase();
            if (p.isEmpty || manifestHost.contains(p)) return true;
            try { return RegExp(p, caseSensitive: false).hasMatch(manifestHost); } catch (_) { return false; }
          });
      if (!hostMatch) continue;
      for (final raw in rule.regex) {
        final s = raw.trim();
        if (s.isEmpty) continue;
        if (RegExp(r'^\d+(?:\.\d+)?$').hasMatch(s) && (double.tryParse(s) ?? 0) > 0) {
          durationPrefixes.add(s);
        } else if (s.contains('#EXT-X-DISCONTINUITY') || s.contains('#EXTINF')) {
          try { updated = updated.replaceAll(RegExp(s), ''); } catch (_) {}
        } else {
          try { segRegexes.add(RegExp(s, caseSensitive: false)); } catch (_) {}
        }
      }
    }
    return (text: updated, segRegexes: segRegexes, durationPrefixes: durationPrefixes);
  }

  static final RegExp _explicitAdPathReg = RegExp(
    r'(?:^|/)(?:ad|ads|adv|advert|promo|guanggao)(?:/|$|[_\-\.])',
    caseSensitive: false,
  );

  ({List<String> headers, List<_PlaylistBlock> blocks, bool hasEndlist}) _splitIntoBlocks(
    String content,
    Uri? baseUri,
  ) {
    final headers = <String>[];
    final blocks = <_PlaylistBlock>[];
    var hasEndlist = false;
    _PlaylistBlock? current;
    var sawBody = false;
    var inCueAd = false;
    double pendingDur = 0;
    String curBlockHost = '';
    String curBlockDir = '';

    _PlaylistBlock ensureBlock(bool discBefore, {bool explicitAdCue = false}) =>
        current ??= (blocks..add(_PlaylistBlock(discBefore: discBefore, explicitAdCue: explicitAdCue))).last;

    void splitImplicitIfChanged(String segHost, String segDir) {
      final prev = current;
      if (prev == null || prev.segmentCount == 0) return;
      final hostDiff = curBlockHost.isNotEmpty && segHost.isNotEmpty && curBlockHost != segHost;
      final dirDiff = curBlockDir.isNotEmpty && segDir.isNotEmpty && curBlockDir != segDir;
      if (!hostDiff && !dirDiff) return;
      final carried = <String>[];
      while (prev.lines.isNotEmpty &&
          (prev.lines.last.startsWith('#EXTINF:') || prev.lines.last.startsWith('#EXT-X-BYTERANGE:'))) {
        carried.insert(0, prev.lines.removeLast());
      }
      current = null;
      final next = ensureBlock(false, explicitAdCue: inCueAd);
      next.lines.addAll(carried);
      curBlockHost = '';
      curBlockDir = '';
    }

    for (final raw in const LineSplitter().convert(content)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == '#EXT-X-ENDLIST') { hasEndlist = true; continue; }
      if (line == '#EXT-X-DISCONTINUITY') {
        sawBody = true;
        current?.discAfter = true;
        current = null;
        curBlockHost = '';
        curBlockDir = '';
        ensureBlock(true, explicitAdCue: inCueAd);
        continue;
      }
      if (line.startsWith('#EXT-X-CUE-OUT')) {
        sawBody = true;
        inCueAd = true;
        current = null;
        curBlockHost = '';
        curBlockDir = '';
        ensureBlock(false, explicitAdCue: true);
        continue;
      }
      if (line.startsWith('#EXT-X-CUE-IN')) {
        sawBody = true;
        inCueAd = false;
        current = null;
        curBlockHost = '';
        curBlockDir = '';
        ensureBlock(false);
        continue;
      }
      if (!sawBody && !line.startsWith('#EXTINF:') && !line.startsWith('#EXT-X-KEY:') && line.startsWith('#')) {
        headers.add(line.startsWith('#EXT-X-MAP') ? _absolutizeTagUri(line, baseUri) : line);
        continue;
      }
      sawBody = true;
      var blk = ensureBlock(false, explicitAdCue: inCueAd);
      if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP')) {
        final abs = _absolutizeTagUri(line, baseUri);
        final m = RegExp(r'METHOD=([A-Z0-9-]+)', caseSensitive: false).firstMatch(abs);
        if (m != null) blk.encMethods.add(m.group(1)!.toUpperCase());
        final uriMatch = RegExp(r'URI="([^"]+)"', caseSensitive: false).firstMatch(abs);
        if (uriMatch != null) {
          final krd = _rootDomain(Uri.tryParse(uriMatch.group(1)!)?.host.toLowerCase() ?? '');
          if (krd.isNotEmpty) blk.keyDomains.add(krd);
        }
        blk.lines.add(abs);
      } else if (line.startsWith('#EXTINF:')) {
        pendingDur = double.tryParse(line.substring(8).split(',').first.trim()) ?? 0;
        blk.lines.add(line);
      } else if (line.startsWith('#')) {
        blk.lines.add(line);
      } else {
        final absUri = _resolveSegmentUri(line, baseUri);
        final segUri = Uri.tryParse(absUri);
        final segHost = segUri?.host.toLowerCase() ?? '';
        final segDir = _dirPrefix(segUri);
        splitImplicitIfChanged(segHost, segDir);
        blk = current!;
        blk.lines.add(absUri);
        blk.segmentCount++;
        blk.totalDuration += pendingDur;
        pendingDur = 0;
        if (segHost.isNotEmpty) {
          blk.hosts.add(segHost);
          curBlockHost = segHost;
          final rd = _rootDomain(segHost);
          if (rd.isNotEmpty) blk.rootDomains.add(rd);
        }
        if (segDir.isNotEmpty) {
          blk.dirPrefixes.add(segDir);
          curBlockDir = segDir;
        }
        if (_explicitAdPathReg.hasMatch(segUri?.path ?? absUri)) blk.isExplicitAdPath = true;
      }
    }
    return (headers: headers, blocks: blocks, hasEndlist: hasEndlist);
  }

  String _pickDominantKey(Map<String, double> totals) {
    var winner = '';
    double best = 0;
    totals.forEach((k, dur) {
      if (dur > best) { best = dur; winner = k; }
    });
    return winner;
  }

  _PlaylistMainContext _analyzeMainContext(List<_PlaylistBlock> blocks) {
    double maxDur = 0, totalDuration = 0, shortDiscDuration = 0;
    var mainEncrypted = false;
    var shortDiscBlocks = 0;
    final hostDur = <String, double>{}, domainDur = <String, double>{}, keyDomainDur = <String, double>{}, dirDur = <String, double>{};
    for (final b in blocks) {
      totalDuration += b.totalDuration;
      if (b.totalDuration > maxDur) maxDur = b.totalDuration;
      if (b.encMethods.contains('AES-128') || b.encMethods.contains('SAMPLE-AES')) mainEncrypted = true;
      if (b.discBefore && b.discAfter && b.segmentCount <= 8 && b.totalDuration <= 45) {
        shortDiscBlocks++;
        shortDiscDuration += b.totalDuration;
      }
      for (final h in b.hosts) { hostDur[h] = (hostDur[h] ?? 0) + b.totalDuration; }
      for (final rd in b.rootDomains) { domainDur[rd] = (domainDur[rd] ?? 0) + b.totalDuration; }
      for (final krd in b.keyDomains) { keyDomainDur[krd] = (keyDomainDur[krd] ?? 0) + b.totalDuration; }
      for (final dp in b.dirPrefixes) { dirDur[dp] = (dirDur[dp] ?? 0) + b.totalDuration; }
    }
    final hasLongMain = blocks.any((b) => b.segmentCount >= 8 || b.totalDuration >= 45);
    final shortRatio = totalDuration > 0 ? shortDiscDuration / totalDuration : 0.0;
    final highDiscDensity = blocks.length >= 10 &&
        (shortRatio >= 0.45 || (maxDur < 120 && (shortDiscBlocks >= 6 || shortDiscBlocks / blocks.length >= 0.45)));
    return _PlaylistMainContext(
      maxDur: maxDur,
      totalDuration: totalDuration,
      mainHost: _pickDominantKey(hostDur),
      mainDomain: _pickDominantKey(domainDur),
      mainKeyDomain: _pickDominantKey(keyDomainDur),
      mainDirPrefix: _pickDominantKey(dirDur),
      mainEncrypted: mainEncrypted,
      hasLongMain: hasLongMain,
      highDiscDensity: highDiscDensity,
    );
  }

  bool _isAdBlock(
    int idx,
    List<_PlaylistBlock> blocks,
    _PlaylistMainContext ctx,
    List<String> durationPrefixes,
  ) {
    final blk = blocks[idx];
    if (blk.segmentCount == 0) return false;
    if (durationPrefixes.isNotEmpty) {
      final durStr = blk.totalDuration.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
      if (durationPrefixes.any((p) => durStr.startsWith(p))) return true;
    }
    if (!ctx.hasLongMain || blk.totalDuration >= ctx.maxDur * 0.6) return false;
    if (blk.explicitAdCue) return true;
    final maxAdSegs = ctx.maxDur >= 180 ? 30 : 11;
    final maxAdDur = ctx.maxDur >= 180 ? math.min(75.0, ctx.maxDur * 0.25) : 45.0;
    if (ctx.mainEncrypted && blk.encMethods.contains('NONE') && blk.segmentCount <= 25 && blk.totalDuration <= 90) return true;
    final isForeignKey = ctx.mainKeyDomain.isNotEmpty && blk.keyDomains.isNotEmpty && !blk.keyDomains.contains(ctx.mainKeyDomain);
    if (isForeignKey && blk.totalDuration <= 75 && blk.segmentCount <= maxAdSegs) return true;
    final isForeignHost = ctx.mainHost.isNotEmpty && blk.hosts.isNotEmpty && !blk.hosts.contains(ctx.mainHost);
    final isForeignDomain = ctx.mainDomain.isNotEmpty && blk.rootDomains.isNotEmpty && !blk.rootDomains.contains(ctx.mainDomain);
    if ((isForeignHost || isForeignDomain) && blk.segmentCount <= maxAdSegs && blk.totalDuration <= maxAdDur) return true;
    final isSandwichedForeignDir = idx > 0 && idx + 1 < blocks.length &&
        ctx.mainDirPrefix.isNotEmpty &&
        blk.dirPrefixes.isNotEmpty &&
        !blk.dirPrefixes.contains(ctx.mainDirPrefix) &&
        blocks[idx - 1].dirPrefixes.contains(ctx.mainDirPrefix) &&
        blocks[idx + 1].dirPrefixes.contains(ctx.mainDirPrefix);
    if (isSandwichedForeignDir && blk.segmentCount <= maxAdSegs && blk.totalDuration <= maxAdDur) return true;
    if (!ctx.highDiscDensity && blk.discBefore && blk.discAfter && blk.segmentCount <= maxAdSegs && blk.totalDuration <= maxAdDur) {
      return true;
    }
    if ((blk.discBefore || blk.discAfter) && blk.isExplicitAdPath && blk.segmentCount <= maxAdSegs && blk.totalDuration <= maxAdDur) {
      return true;
    }
    return false;
  }

  String _dirPrefix(Uri? uri) {
    if (uri == null) return '';
    final path = uri.path;
    final idx = path.lastIndexOf('/');
    if (idx <= 0) return '/';
    return path.substring(0, idx).toLowerCase();
  }

  String _rebuildAndRepair(List<String> headers, List<_PlaylistBlock> kept, bool hasEndlist, {bool preserveOriginalDisc = false}) {
    final out = <String>[...headers];
    var prevHost = '';
    var prevExt = '';
    var prevEnc = '';
    var hasDisc = false;
    var hasAnySeg = false;
    for (var i = 0; i < kept.length; i++) {
      final blk = kept[i];
      final curEnc = blk.encMethods.isNotEmpty ? blk.encMethods.first : '';
      final encChanged = hasAnySeg && curEnc != prevEnc;
      if (i > 0 && (encChanged || (preserveOriginalDisc && (blk.discBefore || kept[i - 1].discAfter))) && !hasDisc) {
        out.add('#EXT-X-DISCONTINUITY');
        hasDisc = true;
      }
      for (final line in blk.lines) {
        if (line.startsWith('#')) { out.add(line); continue; }
        final parsed = Uri.tryParse(line);
        final curHost = parsed?.host.toLowerCase() ?? '';
        final pathSeg = parsed?.path ?? line;
        final dot = pathSeg.lastIndexOf('.');
        final curExt = dot >= 0 ? pathSeg.substring(dot).toLowerCase() : '';
        final hostChanged = prevHost.isNotEmpty && curHost.isNotEmpty && prevHost != curHost;
        final extChanged = prevExt.isNotEmpty && curExt.isNotEmpty && prevExt != curExt &&
            (prevExt == '.ts' || curExt == '.png' || curExt == '.jpg');
        if ((hostChanged || extChanged) && !hasDisc && hasAnySeg) {
          out.add('#EXT-X-DISCONTINUITY');
        }
        out.add(line);
        prevHost = curHost;
        prevExt = curExt;
        prevEnc = curEnc;
        hasDisc = false;
        hasAnySeg = true;
      }
    }
    if (hasEndlist) out.add('#EXT-X-ENDLIST');
    return out.join('\n');
  }

  /// 缓存清洗后的 M3U8 并返回本地代理 URL
  String registerPlaylist(String url, String cleanedContent) {
    final key = md5.convert(utf8.encode('$url|$cleanedContent')).toString();
    _cachedPlaylists.remove(key);
    _cachedPlaylists[key] = cleanedContent;
    while (_cachedPlaylists.length > _maxEntries) {
      _cachedPlaylists.remove(_cachedPlaylists.keys.first);
    }
    final proxy = LocalMediaProxyService.instance;
    if (proxy.isRunning && proxy.port > 0) {
      return 'http://127.0.0.1:${proxy.port}/cached-m3u8/$key.m3u8';
    }
    return _writeFallbackFile(key, cleanedContent);
  }

  String? getPlaylistByKey(String key) => _cachedPlaylists[key];

  String _writeFallbackFile(String key, String content) {
    try {
      final dir = Directory(p.join(Directory.systemTemp.path, 'deepcloud_m3u8_cache'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final existing = dir.listSync().whereType<File>().toList();
      if (existing.length >= 64) {
        existing.sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
        for (final f in existing.take(existing.length - 48)) {
          try { f.deleteSync(); } catch (_) {}
        }
      }
      final file = File(p.join(dir.path, '$key.m3u8'));
      file.writeAsStringSync(content);
      return file.uri.toString();
    } catch (_) {
      return 'data:application/vnd.apple.mpegurl;base64,${base64Encode(utf8.encode(content))}';
    }
  }

  String _rootDomain(String host) {
    if (host.isEmpty || RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host)) return host;
    final parts = host.split('.');
    return parts.length >= 2 ? parts.sublist(parts.length - 2).join('.') : host;
  }

  String _absolutizeTagUri(String tagLine, Uri? baseUri) {
    if (baseUri == null) return tagLine;
    return tagLine.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) {
      final raw = m.group(1) ?? '';
      return 'URI="${_resolveSegmentUri(raw, baseUri)}"';
    });
  }

  String _resolveSegmentUri(String segment, Uri? baseUri) {
    final s = segment.trim();
    if (s.isEmpty || s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('//')) return '${baseUri?.scheme ?? 'https'}:$s';
    if (baseUri == null) return s;
    try { return baseUri.resolve(s).toString(); } catch (_) { return s; }
  }

  List<String> _stripMatchedSegments(List<String> lines, List<RegExp> patterns) {
    if (patterns.isEmpty) return lines;
    final result = <String>[];
    for (final line in lines) {
      if (!line.startsWith('#') && patterns.any((re) => re.hasMatch(line))) {
        while (result.isNotEmpty &&
            (result.last.startsWith('#EXTINF:') || result.last.startsWith('#EXT-X-BYTERANGE:'))) {
          result.removeLast();
        }
        continue;
      }
      result.add(line);
    }
    return result;
  }
}
