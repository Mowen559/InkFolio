import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../database/database_schema_migrator.dart';
import '../../database/sync_tombstone_helper.dart';
import '../../engine/sandbox/hiker_storage_bridge.dart';
import '../../sync/webdav_restore_helper.dart';
import '../rule_merge_strategy.dart';
import 'hiker_archive_extract_utils.dart';
import 'rule_group_recommender.dart';

/// 海阔压缩包资源复制、嵌套解压、单事务批量落库与 require.json 映射辅助器
class HikerArchiveBundleHelpers {
  HikerArchiveBundleHelpers._();

  /// 单事务批量合并并持久化规则列表（支持目标分组指定与算法智能推荐分组）
  static Future<List<HikerRule>> mergeAndPersistRules(
    List<HikerRule> incomingList, {
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    bool respectTombstones = false,
    int? defaultRemoteUpdatedAtMs,
  }) async {
    if (incomingList.isEmpty) return const [];
    final mergedRules = <HikerRule>[];
    final availableGroups = (targetGroup != null || useAutoGroupRecommendation)
        ? await AppDatabase.instance.getAllRuleGroups()
        : const <String>[];

    await AppDatabase.instance.runWithDb((db) async {
      if (DatabaseSchemaMigrator.cachedRuleColumns == null ||
          DatabaseSchemaMigrator.cachedRuleColumns!.isEmpty) {
        await DatabaseSchemaMigrator.ensureTableColumns(db);
      }
      final colNames = DatabaseSchemaMigrator.cachedRuleColumns ??
          (await db.rawQuery('PRAGMA table_info(hk_rules)'))
              .map((c) => c['name']?.toString())
              .whereType<String>()
              .toSet();
      DatabaseSchemaMigrator.cachedRuleColumns = colNames;

      await db.transaction((txn) async {
        final existingRows = await txn.query('hk_rules');
        final existingByTitle = <String, HikerRule>{};
        final existingList = <HikerRule>[];
        for (final row in existingRows) {
          final existing = HikerRule.fromMap(row);
          if (existing.title.isNotEmpty) {
            existingByTitle[existing.title] = existing;
            existingList.add(existing);
          }
        }

        final batch = txn.batch();
        final now = DateTime.now().millisecondsSinceEpoch;
        final remoteTs = defaultRemoteUpdatedAtMs ?? 0;
        for (final incoming in incomingList) {
          if (respectTombstones &&
              await SyncTombstoneHelper.isSupersededByTombstone(
                txn,
                'hk_rules',
                incoming.id,
                remoteTs,
                entityTitle: incoming.title,
              )) {
            continue;
          }
          final existing = existingByTitle[incoming.title];
          final resolvedGroup = RuleGroupRecommender.resolveEffectiveGroupForImport(
            incoming,
            existing: existing,
            targetGroup: targetGroup,
            useAutoGroupRecommendation: useAutoGroupRecommendation,
            availableGroups: availableGroups,
            existingRules: existingList,
          );
          final baseMerged = RuleMergeStrategy.merge(
            incoming: incoming.copyWith(group: resolvedGroup),
            existing: existing,
          );
          final merged = (targetGroup != null && targetGroup.trim().isNotEmpty)
              ? baseMerged.copyWith(group: targetGroup.trim())
              : baseMerged;
          existingByTitle[merged.title] = merged;
          mergedRules.add(merged);

          final rawMap = merged.toMap();
          rawMap['create_time'] = now;
          rawMap['updated_at'] = respectTombstones ? (remoteTs > 0 ? remoteTs : now) : now;
          rawMap['is_deleted'] = 0;
          final cleanMap = _filterToTableColumns(rawMap, colNames);
          batch.insert('hk_rules', cleanMap, conflictAlgorithm: ConflictAlgorithm.replace);
        }

        try {
          batch.delete('hk_rule_cache');
        } catch (_) {}
        await batch.commit(noResult: true);
        if (!respectTombstones) {
          for (final merged in mergedRules) {
            await SyncTombstoneHelper.clearTombstonesForRule(txn, merged.id, merged.title);
          }
        }
      });
    });

    AppDatabase.clearMemoryRuleCache();
    AppDatabase.instance.onUserDataChanged?.call();
    return mergedRules;
  }

  static Map<String, Object?> _filterToTableColumns(
    Map<String, dynamic> rawMap,
    Set<String> colNames,
  ) {
    final cleanMap = <String, Object?>{};
    for (final col in colNames) {
      if (rawMap.containsKey(col)) {
        cleanMap[col] = rawMap[col];
      } else {
        final lower = col.toLowerCase();
        for (final entry in rawMap.entries) {
          if (entry.key.toLowerCase() == lower) {
            cleanMap[col] = entry.value;
            break;
          }
        }
      }
    }
    return cleanMap;
  }

  /// 单事务批量导入历史记录
  static Future<int> batchImportHistory(List<Map<String, Object?>> records) async {
    if (records.isEmpty) return 0;
    await AppDatabase.instance.runWithDb((db) async {
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in records) {
          final ruleTitle = row['rule_title']?.toString() ?? '';
          final detailUrl = row['detail_url']?.toString().trim() ?? '';
          if (detailUrl.isNotEmpty && detailUrl != 'hiker://empty') {
            batch.delete(
              'hk_history',
              where: 'rule_title = ? AND detail_url = ?',
              whereArgs: [ruleTitle, detailUrl],
            );
          }
          batch.insert('hk_history', row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });
    });
    AppDatabase.instance.onUserDataChanged?.call();
    return records.length;
  }

  /// 单事务批量导入收藏记录
  static Future<int> batchImportFavorites(List<Map<String, Object?>> records) async {
    if (records.isEmpty) return 0;
    await AppDatabase.instance.runWithDb((db) async {
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in records) {
          batch.insert('hk_favorites', row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });
    });
    AppDatabase.instance.onUserDataChanged?.call();
    return records.length;
  }

  /// 单事务批量合并规则订阅源（按 url/id 去重并保留本地已激活源）
  static Future<int> batchImportRuleSources(List<Map<String, dynamic>> sources) async {
    if (sources.isEmpty) return 0;
    int imported = 0;
    await AppDatabase.instance.runWithDb((db) async {
      await db.transaction((txn) async {
        final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_rule_sources');
        final activeRows = await txn.query('hk_rule_sources', columns: ['id'], where: 'is_active = 1', limit: 1);
        bool hasActive = activeRows.isNotEmpty;
        for (final raw in sources) {
          final clean = WebDavRestoreHelper.cleanRuleSourceItem(raw, validCols);
          if (clean == null) continue;
          final existing = await txn.query(
            'hk_rule_sources',
            columns: ['id', 'is_active'],
            where: 'id = ? OR url = ?',
            whereArgs: [clean['id'], clean['url']],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            clean['id'] = existing.first['id'];
            if (existing.first['is_active'] == 1) clean['is_active'] = 1;
          } else if (hasActive) {
            clean['is_active'] = 0;
          } else if (clean['is_active'] == 1) {
            hasActive = true;
          }
          await txn.insert('hk_rule_sources', clean, conflictAlgorithm: ConflictAlgorithm.replace);
          imported++;
        }
      });
    });
    if (imported > 0) AppDatabase.instance.onUserDataChanged?.call();
    return imported;
  }

  /// 单事务批量导入变量配置
  static Future<int> batchPutVars(Map<String, String> kvs) async {
    if (kvs.isEmpty) return 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final entry in kvs.entries) {
      HikerStorageBridge.updateVarMemoryCache(entry.key, entry.value);
    }
    await AppDatabase.instance.runWithDb((db) async {
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final entry in kvs.entries) {
          batch.insert(
            'hk_storage',
            {
              'storage_key': entry.key,
              'storage_value': entry.value,
              'update_time': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    });
    AppDatabase.instance.onUserDataChanged?.call();
    return kvs.length;
  }

  /// 解析 require.json 并与 libs/<basename> / libs/<md5(url)>.js 双向对齐生成 require_map.json
  static Future<void> syncRequireMapAndLibs({
    required File requireJsonFile,
    required String sandboxRoot,
  }) async {
    if (!await requireJsonFile.exists()) return;
    try {
      final raw = (await requireJsonFile.readAsString()).replaceFirst('\uFEFF', '').trim();
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;

      final libsDir = Directory(p.join(sandboxRoot, 'libs'));
      await libsDir.create(recursive: true);
      final mapFile = File(p.join(libsDir.path, 'require_map.json'));
      final mergedMap = <String, String>{};
      if (await mapFile.exists()) {
        try {
          final existingDecoded = jsonDecode(await mapFile.readAsString());
          if (existingDecoded is Map) {
            for (final entry in existingDecoded.entries) {
              mergedMap[entry.key.toString()] = entry.value.toString();
            }
          }
        } catch (_) {}
      }

      for (final item in decoded) {
        if (item is! Map) continue;
        final url = item['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        final urlMd5 = md5.convert(utf8.encode(url)).toString();
        final rawFile = item['file']?.toString().trim() ?? '';
        final baseName = rawFile.isNotEmpty
            ? p.basename(rawFile.replaceAll('\\', '/'))
            : '$urlMd5.js';

        final md5File = File(p.join(libsDir.path, '$urlMd5.js'));
        final namedFile = File(p.join(libsDir.path, baseName));
        if (await namedFile.exists() && !await md5File.exists()) {
          await namedFile.copy(md5File.path);
        }

        if (await md5File.exists()) {
          mergedMap[url] = 'hiker://files/libs/$urlMd5.js';
        } else if (await namedFile.exists()) {
          mergedMap[url] = 'hiker://files/libs/$baseName';
        }
      }

      if (mergedMap.isNotEmpty) {
        await mapFile.writeAsString(jsonEncode(mergedMap));
      }
    } catch (_) {}
  }

  /// 查找并安全解压指定名称的嵌套压缩包（如 rules.zip / data.zip / libs.zip）
  static Future<int> extractNamedNestedZips(
    String searchDir,
    String zipFileName,
    String targetDir,
    List<String> warnings,
  ) async {
    final matches = await HikerArchiveExtractUtils.findFilesRecursive(
      searchDir,
      (_, lower) => lower == zipFileName.toLowerCase(),
    );
    int total = 0;
    for (final z in matches) {
      try {
        total += await HikerArchiveExtractUtils.extractZipFileToDir(z.path, targetDir);
      } catch (e) {
        warnings.add('解压 $zipFileName 失败: $e');
      }
    }
    return total;
  }

  /// 若解压目录下仅包含唯一同名外层规则目录，则解包至内容根以防双层嵌套
  static String unwrapSingleMatchingSubdir(
    String extractDir,
    String safeRuleFolder,
    String originalTitle,
  ) {
    final dir = Directory(extractDir);
    if (!dir.existsSync()) return extractDir;
    final entries = dir.listSync(followLinks: false);
    if (entries.length != 1 || entries.first is! Directory) return extractDir;
    final childName = p.basename(entries.first.path).toLowerCase();
    if (childName == safeRuleFolder.toLowerCase() || childName == originalTitle.trim().toLowerCase()) {
      return entries.first.path;
    }
    return extractDir;
  }

  /// 拷贝解压目录内直放的 rules / data / data2 / libs / hk_files 沙箱资源
  static Future<int> copyDirectAssetFolders(String rootDir, String sandboxRoot) async {
    int copied = 0;
    final pairs = <(String, String)>[
      (p.join(rootDir, 'rules'), p.join(sandboxRoot, 'rules')),
      (p.join(rootDir, 'hk_files', 'rules'), p.join(sandboxRoot, 'rules')),
      (p.join(rootDir, 'data'), p.join(sandboxRoot, 'data')),
      (p.join(rootDir, 'hk_files', 'data'), p.join(sandboxRoot, 'data')),
      (p.join(rootDir, 'data2'), p.join(sandboxRoot, 'data2')),
      (p.join(rootDir, 'libs'), p.join(sandboxRoot, 'libs')),
      (p.join(rootDir, 'hk_files', 'libs'), p.join(sandboxRoot, 'libs')),
    ];
    for (final (src, dst) in pairs) {
      copied += await HikerArchiveExtractUtils.copyDirectoryContents(src, dst);
    }
    return copied;
  }

  /// 批量导入 shared_prefs.zip 或 shared_prefs/ 目录下的 JSON / Android XML 偏好变量
  static Future<int> importSharedPrefs(String extractedDir, List<String> warnings) async {
    final prefsDir = p.join(extractedDir, '_unpacked_shared_prefs');
    final nestedCount = await extractNamedNestedZips(
      extractedDir,
      'shared_prefs.zip',
      prefsDir,
      warnings,
    );

    final candidateDirs = <String>[
      if (nestedCount > 0) prefsDir,
      p.join(extractedDir, 'shared_prefs'),
    ];
    final batchVars = <String, String>{};
    for (final dirPath in candidateDirs) {
      final files = await HikerArchiveExtractUtils.findFilesRecursive(
        dirPath,
        (_, lower) => lower.endsWith('.json') || lower.endsWith('.xml'),
      );
      for (final file in files) {
        try {
          batchVars.addAll(await HikerArchiveExtractUtils.parseSharedPrefsFile(file));
        } catch (e) {
          warnings.add('解析配置 ${p.basename(file.path)} 失败: $e');
        }
      }
    }
    return batchPutVars(batchVars);
  }

  /// 导入 DeepCloud PC 备份包中的 user_data.json（历史足迹与追剧收藏）
  static Future<(int historyCount, int favoriteCount)> importUserDataJson(
    String extractedDir,
    List<String> warnings,
  ) async {
    final userDataFiles = await HikerArchiveExtractUtils.findFilesRecursive(
      extractedDir,
      (_, lower) => lower == 'user_data.json',
    );
    if (userDataFiles.isEmpty) return (0, 0);

    final historyRows = <Map<String, Object?>>[];
    final favoriteRows = <Map<String, Object?>>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      final decoded = jsonDecode(await userDataFiles.first.readAsString());
      if (decoded is! Map) return (0, 0);

      if (decoded['history'] is List) {
        for (final item in decoded['history'] as List) {
          if (item is! Map) continue;
          final videoUrl = item['video_url']?.toString().trim() ?? '';
          final detailUrl = item['source_url']?.toString().trim() ?? '';
          if (videoUrl.isEmpty && detailUrl.isEmpty) continue;
          historyRows.add({
            'rule_title': item['rule_title']?.toString() ?? '备份导入',
            'series_title': item['video_title']?.toString() ?? item['title']?.toString() ?? '',
            'episode_title': item['episode_title']?.toString() ?? '',
            'detail_url': detailUrl,
            'video_url': videoUrl.isNotEmpty ? videoUrl : detailUrl,
            'pic_url': item['pic_url']?.toString(),
            'media_type': '',
            'source_url': detailUrl,
            'extra_json': '',
            'progress': (item['play_position'] as num?)?.toInt() ?? 0,
            'duration': 0,
            'update_time': now,
          });
        }
      }

      if (decoded['collections'] is List) {
        for (final item in decoded['collections'] as List) {
          if (item is! Map) continue;
          final detailUrl =
              item['source_url']?.toString().trim() ?? item['video_url']?.toString().trim() ?? '';
          final title =
              item['video_title']?.toString().trim() ?? item['title']?.toString().trim() ?? '';
          if (detailUrl.isEmpty && title.isEmpty) continue;
          final ruleTitle = item['rule_title']?.toString() ?? '备份导入';
          favoriteRows.add({
            'id': HikerRule.generateStableId('$ruleTitle|$detailUrl|$title'),
            'rule_title': ruleTitle,
            'title': title.isNotEmpty ? title : detailUrl,
            'detail_url': detailUrl,
            'pic_url': item['pic_url']?.toString(),
            'create_time': now,
          });
        }
      }
    } catch (e) {
      warnings.add('导入 user_data.json 失败: $e');
    }

    final hCount = await batchImportHistory(historyRows);
    final fCount = await batchImportFavorites(favoriteRows);
    return (hCount, fCount);
  }
}
