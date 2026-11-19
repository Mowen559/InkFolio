import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'local_media_proxy_service.dart';

/// 海阔视界 M3U8 清洗、相对路径修复与本地代理缓存引擎
/// 对齐原生 JSEngine.fixM3u8 / cacheM3u8 / batchCacheM3u8
class M3u8CleanerService {
  M3u8CleanerService._();
  static final M3u8CleanerService instance = M3u8CleanerService._();

  static const int _maxEntries = 128;
  final LinkedHashMap<String, String> _cachedPlaylists = LinkedHashMap();

  void clear() => _cachedPlaylists.clear();

  /// 修复 M3U8 相对路径、绝对化 #EXT-X-KEY URI，并支持按广告规则与异常断点剔除广告切片
  String fixM3u8(
    String baseUrl,
    String content, {
    List<String> adRegexes = const [],
    bool stripDiscontinuityAds = true,
  }) {
    if (content.trim().isEmpty) return content;
    final baseUri = Uri.tryParse(baseUrl.split('#').first.split(';').first.trim());
    final compiledAds = <RegExp>[];
    for (final raw in adRegexes) {
      if (raw.trim().isEmpty) continue;
      try {
        compiledAds.add(RegExp(raw.trim(), caseSensitive: false));
      } catch (_) {}
    }

    final lines = const LineSplitter().convert(content);
    final normalized = <String>[];
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP')) {
        normalized.add(_absolutizeTagUri(line, baseUri));
      } else if (line.startsWith('#')) {
        normalized.add(line);
      } else {
        normalized.add(_resolveSegmentUri(line, baseUri));
      }
    }

    final filtered = stripDiscontinuityAds
        ? _stripShortDiscontinuityBlocks(normalized)
        : normalized;
    final finalLines = compiledAds.isEmpty
        ? filtered
        : _stripMatchedSegments(filtered, compiledAds);

    return finalLines.join('\n');
  }

  /// 缓存清洗后的 M3U8 并返回本地代理 URL（若代理不可用则写入临时文件返回 file://）
  String registerPlaylist(String url, String cleanedContent) {
    final key = md5.convert(utf8.encode('$url|${cleanedContent.length}')).toString();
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

  /// 供 LocalMediaProxyService 读取内存缓存 M3U8
  String? getPlaylistByKey(String key) => _cachedPlaylists[key];

  String _writeFallbackFile(String key, String content) {
    try {
      final dir = Directory(p.join(Directory.systemTemp.path, 'deepcloud_m3u8_cache'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File(p.join(dir.path, '$key.m3u8'));
      file.writeAsStringSync(content);
      return file.uri.toString();
    } catch (_) {
      return 'data:application/vnd.apple.mpegurl;base64,${base64Encode(utf8.encode(content))}';
    }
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
    try {
      return baseUri.resolve(s).toString();
    } catch (_) {
      return s;
    }
  }

  /// 识别并剔除被成对 #EXT-X-DISCONTINUITY 包裹的短插播广告段（≤ 6 个分片且非首个主内容块）
  List<String> _stripShortDiscontinuityBlocks(List<String> lines) {
    final discIndices = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('#EXT-X-DISCONTINUITY')) {
        discIndices.add(i);
      }
    }
    if (discIndices.length < 2) return lines;

    final removeMask = List<bool>.filled(lines.length, false);
    for (int idx = 0; idx + 1 < discIndices.length; idx++) {
      final start = discIndices[idx];
      final end = discIndices[idx + 1];
      int segmentCount = 0;
      double totalDuration = 0;
      for (int j = start + 1; j < end; j++) {
        if (lines[j].startsWith('#EXTINF:')) {
          segmentCount++;
          final dur = double.tryParse(
                lines[j].substring(8).split(',').first.trim(),
              ) ??
              0;
          totalDuration += dur;
        }
      }
      // 典型插播广告特征：位于两个 DISCONTINUITY 之间，分片数 1~6 且总时长 <= 35s
      if (segmentCount >= 1 && segmentCount <= 6 && totalDuration > 0 && totalDuration <= 35) {
        for (int j = start; j <= end; j++) {
          removeMask[j] = true;
        }
        idx++; // 跳过已配对闭合断点
      }
    }

    final result = <String>[];
    for (int i = 0; i < lines.length; i++) {
      if (!removeMask[i]) result.add(lines[i]);
    }
    return result;
  }

  List<String> _stripMatchedSegments(List<String> lines, List<RegExp> patterns) {
    final result = <String>[];
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.startsWith('#') && patterns.any((re) => re.hasMatch(line))) {
        if (result.isNotEmpty && result.last.startsWith('#EXTINF:')) {
          result.removeLast();
        }
        continue;
      }
      result.add(line);
    }
    return result;
  }
}
