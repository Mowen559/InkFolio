import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';

/// 原版海阔视界 V8.81 (db53) 兼容 SQLite (`hiker_53.db`) 写出器
class HikerSqliteBackupWriter {
  HikerSqliteBackupWriter._();

  static const int hikerDbVersion = 53;
  static const String hikerDbFileName = 'hiker_53.db';

  /// 构建标准海阔 V8.81 SQLite 数据库并返回完整二进制字节
  static Future<List<int>> buildSqliteBytes({
    required List<HikerRule> rules,
    required List<Map<String, dynamic>> history,
    required List<Map<String, dynamic>> favorites,
    Map<String, String> bigTexts = const {},
  }) async {
    AppDatabase.ensureFfiInitialized();
    final tempDir = await Directory.systemTemp.createTemp('hiker_export_db_');
    final tempDbPath = p.join(tempDir.path, hikerDbFileName);
    Database? db;
    try {
      db = await openDatabase(
        tempDbPath,
        version: hikerDbVersion,
        onCreate: (database, _) async {
          await _createLitePalSchema(database);
        },
      );
      await db.execute('PRAGMA user_version = $hikerDbVersion');

      await db.transaction((txn) async {
        for (int i = 0; i < rules.length; i++) {
          await txn.insert('articlelistrule', _ruleToLitePalRow(rules[i], i));
        }
        for (final row in history) {
          final historyRow = _historyToLitePalRow(row);
          await txn.insert('viewhistory', historyRow);
          final posRow = _historyToPlayerPosRow(row);
          if (posRow != null) {
            await txn.insert(
              'playerposhis',
              posRow,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        for (final fav in favorites) {
          await txn.insert('viewcollection', _favoriteToLitePalRow(fav));
        }
        for (final entry in bigTexts.entries) {
          if (entry.key.trim().isEmpty) continue;
          await txn.insert('bigtextdo', {
            'key': entry.key,
            'text': entry.value,
          });
        }
      });

      await db.close();
      db = null;
      return await File(tempDbPath).readAsBytes();
    } finally {
      if (db != null) {
        try {
          await db.close();
        } catch (_) {}
      }
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<void> _createLitePalSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS articlelistrule (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT,
        author TEXT,
        version INTEGER,
        url TEXT,
        col_type TEXT,
        class_name TEXT,
        class_url TEXT,
        find_rule TEXT,
        search_url TEXT,
        searchfind TEXT,
        detail_find_rule TEXT,
        sdetail_find_rule TEXT,
        prerule TEXT,
        pages TEXT,
        icon TEXT,
        group_lpcolumn TEXT,
        order_num INTEGER,
        ua TEXT,
        dependent TEXT,
        ext TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS viewhistory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT,
        url TEXT,
        videourl TEXT,
        picurl TEXT,
        group_lpcolumn TEXT,
        rulebaseurl TEXT,
        params TEXT,
        extradata TEXT,
        lastclick TEXT,
        type TEXT,
        time INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS viewcollection (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        mtitle TEXT,
        mititle TEXT,
        curl TEXT,
        videourl TEXT,
        picurl TEXT,
        group_lpcolumn TEXT,
        params TEXT,
        extradata TEXT,
        lastclick TEXT,
        time INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playerposhis (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playurl TEXT UNIQUE,
        pos INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS fastsearch (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT,
        order_num INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bigtextdo (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        key TEXT,
        text TEXT
      )
    ''');
  }

  static Map<String, Object?> _ruleToLitePalRow(HikerRule rule, int orderNum) {
    final verMatch = RegExp(r'\d+').firstMatch(rule.version);
    final intVer = verMatch != null ? int.tryParse(verMatch.group(0)!) ?? 0 : 0;
    return {
      'title': rule.title,
      'author': rule.author,
      'version': intVer,
      'url': rule.url,
      'col_type': rule.colType,
      'class_name': rule.className ?? '',
      'class_url': rule.classUrl ?? '',
      'find_rule': rule.findRule ?? '',
      'search_url': rule.searchUrl ?? '',
      'searchfind': rule.searchFind ?? '',
      'detail_find_rule': rule.detailFindRule ?? '',
      'sdetail_find_rule': rule.sdetailFindRule ?? '',
      'prerule': rule.preRule ?? '',
      'pages': rule.pages ?? '',
      'icon': rule.icon ?? '',
      'group_lpcolumn': rule.group ?? '默认',
      'order_num': orderNum,
      'ua': rule.ua ?? '',
      'dependent': '',
      'ext': '',
    };
  }

  static Map<String, Object?> _historyToLitePalRow(Map<String, dynamic> row) {
    final seriesTitle = row['series_title']?.toString() ?? '';
    final episodeTitle = row['episode_title']?.toString() ?? '';
    final detailUrl = row['detail_url']?.toString() ?? '';
    final videoUrl = row['video_url']?.toString() ?? '';
    final ruleTitle = row['rule_title']?.toString() ?? '';
    final extraRaw = row['extra_json']?.toString() ?? '';
    return {
      'title': seriesTitle.isNotEmpty ? seriesTitle : episodeTitle,
      'url': detailUrl.isNotEmpty ? detailUrl : videoUrl,
      'videourl': videoUrl.isNotEmpty ? videoUrl : detailUrl,
      'picurl': row['pic_url']?.toString() ?? '',
      'group_lpcolumn': ruleTitle,
      'rulebaseurl': ruleTitle,
      'params': '',
      'extradata': extraRaw,
      'lastclick': episodeTitle,
      'type': detailUrl.isNotEmpty ? '二级列表' : '视频',
      'time': (row['update_time'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
    };
  }

  static Map<String, Object?>? _historyToPlayerPosRow(Map<String, dynamic> row) {
    final progress = (row['progress'] as num?)?.toInt() ?? 0;
    if (progress <= 0) return null;
    final videoUrl = row['video_url']?.toString().trim() ?? '';
    final detailUrl = row['detail_url']?.toString().trim() ?? '';
    final playUrl = videoUrl.isNotEmpty ? videoUrl : detailUrl;
    if (playUrl.isEmpty) return null;
    // 原版海阔 playerposhis.pos 单位为毫秒
    final posMs = progress < 15000 ? progress * 1000 : progress;
    return {
      'playurl': playUrl,
      'pos': posMs,
    };
  }

  static Map<String, Object?> _favoriteToLitePalRow(Map<String, dynamic> fav) {
    final detailUrl = fav['detail_url']?.toString() ?? '';
    return {
      'mtitle': fav['title']?.toString() ?? '',
      'mititle': '',
      'curl': detailUrl,
      'videourl': detailUrl,
      'picurl': fav['pic_url']?.toString() ?? '',
      'group_lpcolumn': fav['rule_title']?.toString() ?? '',
      'params': '',
      'extradata': jsonEncode({'id': fav['id']?.toString() ?? ''}),
      'lastclick': '',
      'time': (fav['create_time'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
    };
  }
}
