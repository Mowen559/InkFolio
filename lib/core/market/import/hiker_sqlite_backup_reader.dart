import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import 'hiker_archive_bundle_helpers.dart';
import 'hiker_archive_models.dart';

/// 海阔视界原版 SQLite 备份库（hiker_*.db / hiker.db）高速批量迁移器
///
/// 完整兼容 LitePal 表结构与 Android WAL 备份头，先快读关源库再单事务批量写入。
class HikerSqliteBackupReader {
  HikerSqliteBackupReader._();

  /// 若备份库文件头第 18/19 字节标记为 WAL (2, 2)，则创建修正为 (1, 1) 的临时副本以防 Android OPEN_READONLY 报错
  static Future<String?> _prepareReadableDbCopyIfWal(String dbPath) async {
    final file = File(dbPath);
    if (!await file.exists()) return null;
    final raf = await file.open();
    List<int> header;
    try {
      header = await raf.read(24);
    } finally {
      await raf.close();
    }
    if (header.length < 20) return null;
    final sig = utf8.decode(header.sublist(0, 15), allowMalformed: true);
    if (sig != 'SQLite format 3') return null;
    if (header[18] != 2 && header[19] != 2) return null;

    final walFile = File('$dbPath-wal');
    if (await walFile.exists() && await walFile.length() > 0) return null;

    final tempCopy = File('${Directory.systemTemp.path}${Platform.pathSeparator}'
        'hiker_db_import_${DateTime.now().microsecondsSinceEpoch}.db');
    final bytes = await file.readAsBytes();
    bytes[18] = 1;
    bytes[19] = 1;
    await tempCopy.writeAsBytes(bytes, flush: true);
    return tempCopy.path;
  }

  static Future<HikerSqliteReadSummary> importFromSqliteFile(String dbPath, {bool respectTombstones = false}) async {
    AppDatabase.ensureFfiInitialized();
    final absDbPath = File(dbPath).absolute.path;
    final warnings = <String>[];
    final patchedCopyPath = await _prepareReadableDbCopyIfWal(absDbPath);
    final effectivePath = patchedCopyPath ?? absDbPath;

    List<Map<String, Object?>> rawRules = const [];
    List<Map<String, Object?>> rawPosHis = const [];
    List<Map<String, Object?>> rawHistory = const [];
    List<Map<String, Object?>> rawCollections = const [];
    List<Map<String, Object?>> rawBigTexts = const [];

    final sourceDb = await openDatabase(
      effectivePath,
      readOnly: patchedCopyPath == null,
      singleInstance: false,
    );
    try {
      final tableRows = await sourceDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableMap = <String, String>{};
      for (final row in tableRows) {
        final name = row['name']?.toString() ?? '';
        if (name.isNotEmpty) tableMap[name.toLowerCase()] = name;
      }

      if (tableMap['articlelistrule'] != null) {
        rawRules = await sourceDb.query(tableMap['articlelistrule']!);
      }
      if (tableMap['playerposhis'] != null) {
        try {
          rawPosHis = await sourceDb.query(tableMap['playerposhis']!);
        } catch (e) {
          warnings.add('读取 playerposhis 失败: $e');
        }
      }
      if (tableMap['viewhistory'] != null) {
        try {
          rawHistory = await sourceDb.query(tableMap['viewhistory']!);
        } catch (e) {
          warnings.add('读取 viewhistory 失败: $e');
        }
      }
      if (tableMap['viewcollection'] != null) {
        try {
          rawCollections = await sourceDb.query(tableMap['viewcollection']!);
        } catch (e) {
          warnings.add('读取 viewcollection 失败: $e');
        }
      }
      final bigTextTable = tableMap['bigtextdo'] ?? tableMap['bigtext'];
      if (bigTextTable != null) {
        try {
          rawBigTexts = await sourceDb.query(bigTextTable);
        } catch (e) {
          debugPrint('[HikerSqliteBackupReader] 读取大文本表跳过: $e');
        }
      }
    } finally {
      await sourceDb.close();
      if (patchedCopyPath != null) {
        try {
          await File(patchedCopyPath).delete();
        } catch (_) {}
      }
    }

    // 1. 解析并单事务批量落库小程序规则
    final parsedRules = <HikerRule>[];
    for (final rawRow in rawRules) {
      try {
        final rule = _rowToHikerRule(rawRow);
        if (rule != null) parsedRules.add(rule);
      } catch (e) {
        warnings.add('跳过异常规则行: $e');
      }
    }
    final importedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(parsedRules, respectTombstones: respectTombstones);

    // 2. 解析断点映射与历史足迹并批量入库
    final posMap = <String, int>{};
    for (final row in rawPosHis) {
      final lower = _lowercaseKeys(row);
      final playUrl = lower['playurl']?.toString().trim() ?? '';
      final rawPos = _asInt(lower['pos']);
      if (playUrl.isNotEmpty && rawPos > 0) {
        posMap[playUrl] = rawPos >= 15000 ? (rawPos ~/ 1000) : rawPos;
      }
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final historyBatch = <Map<String, Object?>>[];
    for (final row in rawHistory) {
      final lower = _lowercaseKeys(row);
      final detailUrl = lower['url']?.toString().trim() ?? '';
      final videoUrl = lower['videourl']?.toString().trim() ?? '';
      final title = lower['title']?.toString().trim() ?? '';
      if (detailUrl.isEmpty && videoUrl.isEmpty && title.isEmpty) continue;
      final ruleTitle = _firstNonEmpty([
        lower['group_lpcolumn']?.toString(),
        lower['group']?.toString(),
        lower['rulebaseurl']?.toString(),
      ], fallback: '海阔导入');
      final lastClick = lower['lastclick']?.toString().trim() ?? '';
      final extraMap = <String, dynamic>{
        if ((lower['params']?.toString() ?? '').isNotEmpty) 'params': lower['params'].toString(),
        if ((lower['extradata']?.toString() ?? '').isNotEmpty) 'extraData': lower['extradata'].toString(),
        if (lastClick.isNotEmpty) 'lastClick': lastClick,
      };
      historyBatch.add({
        'rule_title': ruleTitle,
        'series_title': title.isNotEmpty ? title : ruleTitle,
        'episode_title': lastClick,
        'detail_url': detailUrl,
        'video_url': videoUrl.isNotEmpty ? videoUrl : detailUrl,
        'pic_url': lower['picurl']?.toString(),
        'media_type': (lower['type']?.toString().toLowerCase().contains('audio') ?? false)
            ? 'audio'
            : (videoUrl.isNotEmpty ? 'video' : 'page'),
        'source_url': detailUrl,
        'extra_json': extraMap.isNotEmpty ? jsonEncode(extraMap) : '',
        'progress': posMap[videoUrl] ?? posMap[detailUrl] ?? 0,
        'duration': 0,
        'update_time': now,
      });
    }
    final historyCount = await HikerArchiveBundleHelpers.batchImportHistory(historyBatch);

    // 3. 解析收藏夹并批量入库
    final favoriteBatch = <Map<String, Object?>>[];
    for (final row in rawCollections) {
      final lower = _lowercaseKeys(row);
      final detailUrl = _firstNonEmpty([lower['curl']?.toString(), lower['videourl']?.toString()]);
      final title = _firstNonEmpty([lower['mtitle']?.toString(), lower['mititle']?.toString()]);
      if (detailUrl.isEmpty && title.isEmpty) continue;
      final ruleTitle = _firstNonEmpty([
        lower['group_lpcolumn']?.toString(),
        lower['group']?.toString(),
      ], fallback: '海阔导入');
      favoriteBatch.add({
        'id': HikerRule.generateStableId('$ruleTitle|$detailUrl|$title'),
        'rule_title': ruleTitle,
        'title': title.isNotEmpty ? title : detailUrl,
        'detail_url': detailUrl,
        'pic_url': lower['picurl']?.toString(),
        'create_time': now,
      });
    }
    final favoriteCount = await HikerArchiveBundleHelpers.batchImportFavorites(favoriteBatch);

    // 4. 解析大文本配置并批量入库
    final bigTextVars = <String, String>{};
    for (final row in rawBigTexts) {
      final lower = _lowercaseKeys(row);
      final key = _firstNonEmpty([
        lower['key']?.toString(),
        lower['name']?.toString(),
        lower['id']?.toString(),
      ]);
      final val = lower['value']?.toString() ??
          lower['text']?.toString() ??
          lower['content']?.toString() ??
          '';
      if (key.isEmpty || val.isEmpty) continue;
      bigTextVars['hiker_bigtext:$key'] = val;
    }
    final varCount = await HikerArchiveBundleHelpers.batchPutVars(bigTextVars);

    return HikerSqliteReadSummary(
      importedRules: importedRules,
      historyCount: historyCount,
      favoriteCount: favoriteCount,
      varCount: varCount,
      warnings: warnings,
    );
  }

  static HikerRule? _rowToHikerRule(Map<String, Object?> rawRow) {
    final lower = _lowercaseKeys(rawRow);
    final title = _firstNonEmpty([
      lower['title']?.toString(),
      lower['rule_name']?.toString(),
      lower['name']?.toString(),
    ]);
    if (title.isEmpty) return null;

    final normalized = <String, dynamic>{};
    for (final entry in rawRow.entries) {
      final k = entry.key;
      if (k.toLowerCase() == 'id') continue;
      if (entry.value != null) normalized[k] = entry.value;
    }
    normalized['title'] = title;
    if (lower['group_lpcolumn'] != null && normalized['group'] == null) {
      normalized['group'] = lower['group_lpcolumn'];
    }
    if (lower['searchfind'] != null && normalized['searchFind'] == null) {
      normalized['searchFind'] = lower['searchfind'];
    }
    if (lower['prerule'] != null && normalized['preRule'] == null) {
      normalized['preRule'] = lower['prerule'];
    }
    return HikerRule.fromJson(normalized);
  }

  static Map<String, Object?> _lowercaseKeys(Map<String, Object?> row) {
    final map = <String, Object?>{};
    for (final entry in row.entries) {
      map[entry.key.toLowerCase()] = entry.value;
    }
    return map;
  }

  static String _firstNonEmpty(List<String?> candidates, {String fallback = ''}) {
    for (final c in candidates) {
      final trimmed = c?.trim() ?? '';
      if (trimmed.isNotEmpty) return trimmed;
    }
    return fallback;
  }

  static int _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}
