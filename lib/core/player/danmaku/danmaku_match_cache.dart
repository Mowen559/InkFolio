import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../../database/app_database.dart';
import '../danmaku_service.dart';
import 'danmaku_matcher_utils.dart';

/// 弹幕记忆缓存条目
class DanmakuCacheEntry {
  final String source; // 'dandanplay' | 'bilibili'
  final int episodeId;
  final String animeTitle;
  final String episodeTitle;
  final int updatedAtMs;

  const DanmakuCacheEntry({
    required this.source,
    required this.episodeId,
    required this.animeTitle,
    required this.episodeTitle,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'source': source,
        'episodeId': episodeId,
        'animeTitle': animeTitle,
        'episodeTitle': episodeTitle,
        'updatedAtMs': updatedAtMs,
      };

  factory DanmakuCacheEntry.fromJson(Map<String, dynamic> map) => DanmakuCacheEntry(
        source: map['source']?.toString() ?? 'dandanplay',
        episodeId: (map['episodeId'] is num) ? (map['episodeId'] as num).toInt() : 0,
        animeTitle: map['animeTitle']?.toString() ?? '',
        episodeTitle: map['episodeTitle']?.toString() ?? '',
        updatedAtMs: (map['updatedAtMs'] is num) ? (map['updatedAtMs'] as num).toInt() : 0,
      );
}

/// 弹幕本地持久化记忆缓存与同目录伴生 XML 自动探测器
class DanmakuMatchCache {
  DanmakuMatchCache._();

  static const String _prefix = 'danmaku_match_cache_v1:';

  static String buildCacheKey({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) {
    final cleanSeries = DanmakuMatcherUtils.cleanSearchTitle(seriesTitle);
    final epNum = DanmakuMatcherUtils.extractEpisodeNumber(episodeTitle);
    final raw = cleanSeries.isNotEmpty
        ? '$cleanSeries#${epNum ?? episodeTitle.trim()}'
        : videoUrl.split('?').first.trim();
    return '$_prefix${md5.convert(utf8.encode(raw)).toString()}';
  }

  /// 读取记忆缓存（自动剔除通用分集名被脏缓存污染的历史条目）
  static Future<DanmakuCacheEntry?> get({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) async {
    try {
      final key = buildCacheKey(
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
      final raw = await AppDatabase.instance.getVar(key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final entry = DanmakuCacheEntry.fromJson(Map<String, dynamic>.from(decoded));
      if (entry.episodeId <= 0) return null;

      final stem = seriesTitle.replaceAll(RegExp(r'\.[^.]+$'), '').trim();
      final isGeneric = DanmakuMatcherUtils.isInvalidCandidate(stem) || stem.length <= 2;
      if (isGeneric && entry.animeTitle.isNotEmpty && !entry.animeTitle.contains(stem)) {
        await AppDatabase.instance.deleteVar(key);
        return null;
      }
      return entry;
    } catch (_) {
      return null;
    }
  }

  static Future<void> put({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
    required DanmakuCacheEntry entry,
  }) async {
    try {
      final key = buildCacheKey(
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
      );
      await AppDatabase.instance.putVar(key, jsonEncode(entry.toJson()));
    } catch (_) {}
  }

  /// 自动探测本地视频同目录同名 `.xml` 伴生弹幕文件
  static Future<({List<DanmakuItem> items, String fileName})?> tryLoadLocalSiblingXml(String videoPathOrUri) async {
    if (!DanmakuMatcherUtils.isLocalFilePath(videoPathOrUri)) return null;
    try {
      final localPath = DanmakuMatcherUtils.normalizeLocalPath(videoPathOrUri);
      final dir = p.dirname(localPath);
      final stem = p.basenameWithoutExtension(localPath);
      if (stem.isEmpty) return null;

      for (final ext in const ['.xml', '.XML']) {
        final xmlFile = File(p.join(dir, '$stem$ext'));
        if (await xmlFile.exists()) {
          final content = await xmlFile.readAsString();
          final items = DanmakuItem.parseXmlDanmaku(content);
          if (items.isNotEmpty) {
            items.sort((a, b) => a.time.compareTo(b.time));
            return (items: items, fileName: p.basename(xmlFile.path));
          }
        }
      }
    } catch (_) {}
    return null;
  }
}
