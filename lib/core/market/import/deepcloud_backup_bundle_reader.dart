import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../sync/sync_storage_filter.dart';
import 'hiker_archive_bundle_helpers.dart';
import 'hiker_archive_extract_utils.dart';

/// 墨海云笈专属 `.dcbackup` 全量备份解包与无损还原器（`deepcloud-full-backup-v2`）
class DeepCloudBackupBundleReader {
  DeepCloudBackupBundleReader._();

  static const List<int> snapshotMagic = <int>[0x44, 0x43, 0x42, 0x4B, 0x56, 0x32, 0x30, 0x31]; // DCBKV201

  static Future<(List<HikerRule> rules, int historyCount, int favoriteCount, int assetCount, int varCount)>
      importFromExtractedDir(
    String extractedDir,
    String sandboxRoot, {
    bool respectTombstones = false,
  }) async {
    final snapFile = File(p.join(extractedDir, 'payload.dcsnap'));
    if (!await snapFile.exists()) {
      throw const FormatException('墨海云笈备份包缺少 payload.dcsnap 数据载荷');
    }
    final rawBytes = await snapFile.readAsBytes();
    if (rawBytes.length <= snapshotMagic.length) {
      throw const FormatException('墨海云笈备份载荷长度异常');
    }
    for (int i = 0; i < snapshotMagic.length; i++) {
      if (rawBytes[i] != snapshotMagic[i]) {
        throw const FormatException('墨海云笈备份载荷签名校验失败');
      }
    }

    final jsonText = utf8.decode(zlib.decode(rawBytes.sublist(snapshotMagic.length)));
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('墨海云笈备份载荷格式无效');
    }
    return importFromDecodedMap(
      decoded,
      extractedDir: extractedDir,
      sandboxRoot: sandboxRoot,
      respectTombstones: respectTombstones,
    );
  }

  static Future<(List<HikerRule> rules, int historyCount, int favoriteCount, int assetCount, int varCount)>
      importFromDecodedMap(
    Map<dynamic, dynamic> decoded, {
    String? extractedDir,
    String? sandboxRoot,
    bool respectTombstones = false,
  }) async {
    if (respectTombstones && decoded['tombstones'] is List) {
      await AppDatabase.instance.applySnapshotTombstones(decoded['tombstones'] as List);
    }

    // 1. 恢复小程序规则（逐条提取真实 updated_at，避免导出时间 exportedAtMs 误覆盖较新的本地删除墓碑）
    final parsedRules = <HikerRule>[];
    final perRuleUpdatedAtMs = <String, int>{};
    if (decoded['rules'] is List) {
      for (final r in decoded['rules'] as List) {
        if (r is! Map) continue;
        final ruleMap = r is Map<String, dynamic> ? r : Map<String, dynamic>.from(r);
        final rule = HikerRule.fromJson(ruleMap);
        parsedRules.add(rule);
        final ts = (ruleMap['updated_at'] as num?)?.toInt() ??
            (ruleMap['create_time'] as num?)?.toInt() ??
            0;
        if (ts > 0) {
          if (rule.id.isNotEmpty) perRuleUpdatedAtMs[rule.id] = ts;
          if (rule.title.isNotEmpty) perRuleUpdatedAtMs['title:${rule.title}'] = ts;
        }
      }
    }
    final mergedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(
      parsedRules,
      respectTombstones: respectTombstones,
      perRuleUpdatedAtMs: perRuleUpdatedAtMs,
    );

    // 1.5 恢复规则订阅仓库
    final rawRuleSources = decoded['ruleSources'] ?? decoded['rule_sources'];
    if (rawRuleSources is List) {
      await HikerArchiveBundleHelpers.batchImportRuleSources(
        rawRuleSources.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }

    // 2. 恢复播放足迹与断点
    final now = DateTime.now().millisecondsSinceEpoch;
    final historyRows = <Map<String, Object?>>[];
    if (decoded['history'] is List) {
      for (final item in decoded['history'] as List) {
        if (item is! Map) continue;
        final videoUrl = (item['video_url'] ?? item['videourl'])?.toString().trim() ?? '';
        final detailUrl = (item['detail_url'] ?? item['source_url'])?.toString().trim() ?? '';
        if (videoUrl.isEmpty && detailUrl.isEmpty) continue;
        final rawPos = (item['play_position'] ?? item['progress'] as num?)?.toInt() ?? 0;
        final progressSec = rawPos >= 15000 ? (rawPos ~/ 1000) : rawPos;
        historyRows.add({
          'rule_title': item['rule_title']?.toString() ?? '备份导入',
          'series_title': (item['series_title'] ?? item['video_title'] ?? item['title'])?.toString() ?? '',
          'episode_title': item['episode_title']?.toString() ?? '',
          'detail_url': detailUrl,
          'video_url': videoUrl.isNotEmpty ? videoUrl : detailUrl,
          'pic_url': item['pic_url']?.toString(),
          'media_type': item['media_type']?.toString() ?? '',
          'source_url': detailUrl,
          'extra_json': item['extra_json']?.toString() ?? '',
          'progress': progressSec,
          'duration': (item['duration'] as num?)?.toInt() ?? 0,
          'update_time': (item['update_time'] as num?)?.toInt() ?? now,
        });
      }
    }
    final historyCount = await HikerArchiveBundleHelpers.batchImportHistory(historyRows);

    // 3. 恢复收藏记录
    final favoriteRows = <Map<String, Object?>>[];
    if (decoded['collections'] is List) {
      for (final item in decoded['collections'] as List) {
        if (item is! Map) continue;
        final detailUrl = (item['detail_url'] ?? item['source_url'] ?? item['video_url'])?.toString().trim() ?? '';
        final title = (item['title'] ?? item['video_title'])?.toString().trim() ?? '';
        if (detailUrl.isEmpty && title.isEmpty) continue;
        final ruleTitle = item['rule_title']?.toString() ?? '备份导入';
        favoriteRows.add({
          'id': HikerRule.generateStableId('$ruleTitle|$detailUrl|$title'),
          'rule_title': ruleTitle,
          'title': title.isNotEmpty ? title : detailUrl,
          'detail_url': detailUrl,
          'pic_url': item['pic_url']?.toString(),
          'create_time': (item['create_time'] as num?)?.toInt() ?? now,
        });
      }
    }
    final favoriteCount = await HikerArchiveBundleHelpers.batchImportFavorites(favoriteRows);

    // 4. 恢复偏好变量、大文本与聚合搜索词
    final batchVars = <String, String>{};
    int exportedPrefCount = 0;
    if (decoded['prefs'] is Map) {
      for (final entry in (decoded['prefs'] as Map).entries) {
        final k = entry.key.toString().trim();
        if (k.isEmpty || entry.value == null || SyncStorageFilter.isLocalOnlyStorageKey(k)) continue;
        final normalizedKey = (k.contains('@') && !k.startsWith('my:'))
            ? 'my:${k.substring(0, k.indexOf('@'))}:${k.substring(k.indexOf('@') + 1)}'
            : k;
        batchVars[normalizedKey] = entry.value.toString();
        exportedPrefCount++;
      }
    }
    if (decoded['bigTexts'] is Map) {
      for (final entry in (decoded['bigTexts'] as Map).entries) {
        final k = entry.key.toString().trim();
        if (k.isNotEmpty && entry.value != null) {
          batchVars['hiker_bigtext:$k'] = entry.value.toString();
        }
      }
    }
    if (decoded['fastSearch'] is List) {
      batchVars['hiker_fastsearch_items'] = jsonEncode(decoded['fastSearch']);
    }
    await HikerArchiveBundleHelpers.batchPutVars(batchVars);

    // 5. 恢复 dc_vfs/ 沙箱目录资产（仅磁盘压缩包携带目录）
    int assets = 0;
    if (extractedDir != null && sandboxRoot != null) {
      final vfsRoot = p.join(extractedDir, 'dc_vfs');
      for (final sub in const ['rules', 'data', 'data2', 'libs']) {
        assets += await HikerArchiveExtractUtils.copyDirectoryContents(
          p.join(vfsRoot, sub),
          p.join(sandboxRoot, sub),
        );
      }
    }

    return (mergedRules, historyCount, favoriteCount, assets, exportedPrefCount);
  }
}
