import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../rule_merge_strategy.dart';
import 'hiker_archive_models.dart';

/// 海阔视界原版 SQLite 备份库（hiker_*.db / hiker.db）只读解析与迁移器
///
/// 完整兼容 LitePal 生成的表结构：
/// - `articlelistrule`：小程序规则全量字段
/// - `playerposhis` + `viewhistory`：历史观看足迹与断点进度
/// - `viewcollection`：追剧/书签收藏
/// - `bigtextdo` / `bigtext`：大文本存储（含订阅列表与排序配置）
class HikerSqliteBackupReader {
  HikerSqliteBackupReader._();

  static Future<HikerSqliteReadSummary> importFromSqliteFile(String dbPath) async {
    AppDatabase.ensureFfiInitialized();
    final warnings = <String>[];
    final importedRules = <HikerRule>[];
    int historyCount = 0;
    int favoriteCount = 0;
    int varCount = 0;

    final sourceDb = await openDatabase(dbPath, readOnly: true);
    try {
      final tableRows = await sourceDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableMap = <String, String>{};
      for (final row in tableRows) {
        final name = row['name']?.toString() ?? '';
        if (name.isNotEmpty) tableMap[name.toLowerCase()] = name;
      }

      // 1. 导入小程序规则 (articlelistrule)
      final ruleTable = tableMap['articlelistrule'];
      if (ruleTable != null) {
        final rows = await sourceDb.query(ruleTable);
        for (final rawRow in rows) {
          try {
            final rule = _rowToHikerRule(rawRow);
            if (rule == null) continue;
            final existing = await AppDatabase.instance.getRuleByTitle(rule.title);
            final merged = RuleMergeStrategy.merge(incoming: rule, existing: existing);
            await AppDatabase.instance.insertOrUpdateRule(merged);
            importedRules.add(merged);
          } catch (e) {
            warnings.add('跳过异常规则行: $e');
          }
        }
      }

      // 2. 读取播放断点映射表 (playerposhis)
      final posMap = <String, int>{};
      final posTable = tableMap['playerposhis'];
      if (posTable != null) {
        try {
          final posRows = await sourceDb.query(posTable);
          for (final row in posRows) {
            final lower = _lowercaseKeys(row);
            final playUrl = lower['playurl']?.toString().trim() ?? '';
            final rawPos = _asInt(lower['pos']);
            if (playUrl.isNotEmpty && rawPos > 0) {
              // HikerView Android 将 PlayerPosHis.pos 存为毫秒，PC 导出为秒
              posMap[playUrl] = rawPos >= 15000 ? (rawPos ~/ 1000) : rawPos;
            }
          }
        } catch (e) {
          warnings.add('读取 playerposhis 失败: $e');
        }
      }

      // 3. 导入历史足迹 (viewhistory)
      final historyTable = tableMap['viewhistory'];
      if (historyTable != null) {
        try {
          final rows = await sourceDb.query(historyTable);
          for (final row in rows) {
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
            final progress = posMap[videoUrl] ?? posMap[detailUrl] ?? 0;
            await AppDatabase.instance.recordHistory(
              ruleTitle: ruleTitle,
              seriesTitle: title.isNotEmpty ? title : ruleTitle,
              episodeTitle: lastClick,
              detailUrl: detailUrl,
              videoUrl: videoUrl.isNotEmpty ? videoUrl : detailUrl,
              picUrl: lower['picurl']?.toString(),
              mediaType: (lower['type']?.toString().toLowerCase().contains('audio') ?? false)
                  ? 'audio'
                  : (videoUrl.isNotEmpty ? 'video' : 'page'),
              sourceUrl: detailUrl,
              extraJson: extraMap.isNotEmpty ? jsonEncode(extraMap) : '',
              progress: progress,
            );
            historyCount++;
          }
        } catch (e) {
          warnings.add('导入 viewhistory 失败: $e');
        }
      }

      // 4. 导入收藏夹 (viewcollection)
      final collTable = tableMap['viewcollection'];
      if (collTable != null) {
        try {
          final rows = await sourceDb.query(collTable);
          for (final row in rows) {
            final lower = _lowercaseKeys(row);
            final detailUrl = _firstNonEmpty([
              lower['curl']?.toString(),
              lower['videourl']?.toString(),
            ]);
            final title = _firstNonEmpty([
              lower['mtitle']?.toString(),
              lower['mititle']?.toString(),
            ]);
            if (detailUrl.isEmpty && title.isEmpty) continue;
            final ruleTitle = _firstNonEmpty([
              lower['group_lpcolumn']?.toString(),
              lower['group']?.toString(),
            ], fallback: '海阔导入');
            final favId = HikerRule.generateStableId('$ruleTitle|$detailUrl|$title');
            await AppDatabase.instance.addFavorite(
              id: favId,
              ruleTitle: ruleTitle,
              title: title.isNotEmpty ? title : detailUrl,
              detailUrl: detailUrl,
              picUrl: lower['picurl']?.toString(),
            );
            favoriteCount++;
          }
        } catch (e) {
          warnings.add('导入 viewcollection 失败: $e');
        }
      }

      // 5. 导入大文本配置 (bigtextdo / bigtext)
      final bigTextTable = tableMap['bigtextdo'] ?? tableMap['bigtext'];
      if (bigTextTable != null) {
        try {
          final rows = await sourceDb.query(bigTextTable);
          for (final row in rows) {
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
            await AppDatabase.instance.putVar('hiker_bigtext:$key', val);
            varCount++;
          }
        } catch (e) {
          debugPrint('[HikerSqliteBackupReader] 读取大文本表跳过: $e');
        }
      }
    } finally {
      await sourceDb.close();
    }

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

    // 构造规范化的规则 Map，避免 SQLite 自增整数 id 覆盖客户端确定性 rule_xxx ID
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
