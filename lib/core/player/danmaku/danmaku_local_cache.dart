import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../config/app_directory_resolver.dart';
import '../danmaku_service.dart';
import 'danmaku_matcher_utils.dart';

/// 本地缓存单集弹幕摘要（供存储与缓存管理页面展示与单条删除）
class DanmakuCachedSummary {
  final String fileName;
  final String seriesTitle;
  final String episodeTitle;
  final String sourceLabel;
  final String matchedTitle;
  final int itemCount;
  final int sizeBytes;
  final int savedAtMs;
  final int remainingMinutes;
  final bool isExpired;

  const DanmakuCachedSummary({
    required this.fileName,
    required this.seriesTitle,
    required this.episodeTitle,
    required this.sourceLabel,
    required this.matchedTitle,
    required this.itemCount,
    required this.sizeBytes,
    required this.savedAtMs,
    required this.remainingMinutes,
    required this.isExpired,
  });
}

/// 弹幕本地持久化正文缓存（优先读取本地，30 分钟内不对同一剧集重复联网拉取）
class DanmakuLocalCache {
  DanmakuLocalCache._();

  static const String dirName = 'danmaku_cache';
  static const Duration defaultTtl = Duration(minutes: 30);

  @visibleForTesting
  static Directory? debugDirOverride;

  static Future<Directory?> _resolveCacheDir({bool create = false}) async {
    try {
      final dir = debugDirOverride ?? Directory(p.join((await AppDirectoryResolver.resolveCacheDirectory()).path, dirName));
      if (!dir.existsSync() && create) {
        await dir.create(recursive: true);
      }
      return dir.existsSync() ? dir : null;
    } catch (_) {
      return null;
    }
  }

  static String _buildFileName({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) {
    final cleanSeries = DanmakuMatcherUtils.cleanSearchTitle(seriesTitle);
    final epNum = DanmakuMatcherUtils.extractEpisodeNumber(episodeTitle);
    final raw = cleanSeries.isNotEmpty
        ? '$cleanSeries#${epNum ?? episodeTitle.trim()}'
        : videoUrl.split('?').first.trim();
    return '${md5.convert(utf8.encode(raw)).toString()}.json';
  }

  static Future<({List<DanmakuItem> items, String sourceLabel, String? matchedTitle})?> getFresh({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
    List<String> altSeriesTitles = const [],
    DateTime? now,
    Duration ttl = defaultTtl,
  }) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return null;
    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final candidates = <String>[seriesTitle, ...altSeriesTitles];

    for (final s in candidates) {
      if (s.trim().isEmpty && candidates.length > 1) continue;
      final file = File(p.join(dir.path, _buildFileName(seriesTitle: s, episodeTitle: episodeTitle, videoUrl: videoUrl)));
      if (!file.existsSync()) continue;
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        final savedAtMs = (decoded['savedAtMs'] is num) ? (decoded['savedAtMs'] as num).toInt() : 0;
        if (savedAtMs <= 0 || currentMs - savedAtMs >= ttl.inMilliseconds) continue;
        final rawItems = decoded['items'];
        if (rawItems is! List || rawItems.isEmpty) continue;

        final items = <DanmakuItem>[];
        for (final row in rawItems) {
          if (row is! List || row.length < 4) continue;
          final time = (row[0] is num) ? (row[0] as num).toDouble() : 0.0;
          final mode = (row[1] is num) ? (row[1] as num).toInt() : 1;
          final colorVal = (row[2] is num) ? (row[2] as num).toInt() : 0xFFFFFF;
          final text = row[3]?.toString() ?? '';
          if (text.isEmpty) continue;
          items.add(DanmakuItem(time: time, mode: mode, color: Color(0xFF000000 | colorVal), text: text));
        }
        if (items.isEmpty) continue;
        final baseSource = decoded['sourceLabel']?.toString().trim() ?? '本地缓存';
        final label = baseSource.contains('缓存') ? baseSource : '$baseSource (本地缓存)';
        final matched = decoded['matchedTitle']?.toString();
        return (items: items, sourceLabel: label, matchedTitle: matched);
      } catch (_) {}
    }
    return null;
  }

  static Future<void> put({
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
    required List<DanmakuItem> items,
    required String sourceLabel,
    String? matchedTitle,
    DateTime? now,
  }) async {
    if (items.isEmpty) return;
    final dir = await _resolveCacheDir(create: true);
    if (dir == null) return;
    try {
      final fileName = _buildFileName(seriesTitle: seriesTitle, episodeTitle: episodeTitle, videoUrl: videoUrl);
      final file = File(p.join(dir.path, fileName));
      final payload = {
        'seriesTitle': DanmakuMatcherUtils.cleanSearchTitle(seriesTitle).isNotEmpty
            ? DanmakuMatcherUtils.cleanSearchTitle(seriesTitle)
            : seriesTitle.trim(),
        'episodeTitle': episodeTitle.trim(),
        'sourceLabel': sourceLabel,
        'matchedTitle': matchedTitle ?? '',
        'savedAtMs': (now ?? DateTime.now()).millisecondsSinceEpoch,
        'items': items.map((e) => [e.time, e.mode, e.color.value & 0xFFFFFF, e.text]).toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  static Future<List<DanmakuCachedSummary>> listEntries({
    DateTime? now,
    Duration ttl = defaultTtl,
  }) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return const [];
    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final list = <DanmakuCachedSummary>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final sizeBytes = await entity.length();
        final decoded = jsonDecode(await entity.readAsString());
        if (decoded is! Map) continue;
        final savedAtMs = (decoded['savedAtMs'] is num) ? (decoded['savedAtMs'] as num).toInt() : 0;
        final rawItems = decoded['items'];
        final count = rawItems is List ? rawItems.length : 0;
        final ageMs = currentMs - savedAtMs;
        final isExpired = savedAtMs <= 0 || ageMs >= ttl.inMilliseconds;
        final remMin = isExpired ? 0 : ((ttl.inMilliseconds - ageMs) / 60000).ceil();
        list.add(DanmakuCachedSummary(
          fileName: p.basename(entity.path),
          seriesTitle: decoded['seriesTitle']?.toString() ?? '未知剧集',
          episodeTitle: decoded['episodeTitle']?.toString() ?? '',
          sourceLabel: decoded['sourceLabel']?.toString() ?? '本地缓存',
          matchedTitle: decoded['matchedTitle']?.toString() ?? '',
          itemCount: count,
          sizeBytes: sizeBytes,
          savedAtMs: savedAtMs,
          remainingMinutes: remMin,
          isExpired: isExpired,
        ));
      } catch (_) {}
    }
    list.sort((a, b) => b.savedAtMs.compareTo(a.savedAtMs));
    return list;
  }

  static Future<({int entryCount, int totalBytes})> getStats() async {
    final dir = await _resolveCacheDir();
    if (dir == null) return (entryCount: 0, totalBytes: 0);
    int count = 0;
    int bytes = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.json')) {
        count++;
        bytes += await entity.length().catchError((_) => 0);
      }
    }
    return (entryCount: count, totalBytes: bytes);
  }

  static Future<void> deleteEntry(String fileName) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return;
    final file = File(p.join(dir.path, p.basename(fileName)));
    if (file.existsSync()) {
      await file.delete().catchError((_) => file);
    }
  }

  static Future<void> clearAll() async {
    final dir = await _resolveCacheDir();
    if (dir == null) return;
    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
}
