import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../domain/models/rule.dart';

/// 移动端本地核心 SQLite 数据库中枢 (支持规则、隔离变量、历史记录、收藏夹与全端同步快照)
class AppDatabase {
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;

  AppDatabase._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('deepcloud_mobile.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    // 桌面平台 (Windows / Linux / macOS) 自动装配 FFI 数据库驱动引擎
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future _createDB(Database db, int version) async {
    // 1. 小程序规则表 (对齐海阔 ArticleListRule 与 DeepCloud 桌面端)
    await db.execute('''
      CREATE TABLE hk_rules (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL UNIQUE,
        author TEXT,
        version TEXT,
        url TEXT,
        col_type TEXT,
        find_rule TEXT,
        search_url TEXT,
        search_find TEXT,
        detail_find_rule TEXT,
        sdetail_find_rule TEXT,
        preRule TEXT,
        pages TEXT,
        icon TEXT,
        rule_group TEXT DEFAULT '默认',
        ua TEXT,
        source_json TEXT,
        create_time INTEGER
      )
    ''');

    // 2. 规则变量存储表 (移动端 title + "@" + key 强前缀物理隔离)
    await db.execute('''
      CREATE TABLE hk_storage (
        storage_key TEXT PRIMARY KEY,
        storage_value TEXT,
        update_time INTEGER
      )
    ''');

    // 3. 影视播放足迹历史表
    await db.execute('''
      CREATE TABLE hk_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        rule_title TEXT,
        series_title TEXT,
        episode_title TEXT,
        detail_url TEXT,
        video_url TEXT,
        pic_url TEXT,
        progress INTEGER,
        duration INTEGER,
        update_time INTEGER
      )
    ''');

    // 4. 影视收藏与书签表
    await db.execute('''
      CREATE TABLE hk_favorites (
        id TEXT PRIMARY KEY,
        rule_title TEXT,
        title TEXT NOT NULL,
        detail_url TEXT NOT NULL,
        pic_url TEXT,
        create_time INTEGER
      )
    ''');

    // 5. 离线缓存下载任务表 (脱机自治)
    await db.execute('''
      CREATE TABLE hk_downloads (
        id TEXT PRIMARY KEY,
        rule_title TEXT,
        series_title TEXT,
        episode_title TEXT,
        video_url TEXT,
        local_path TEXT,
        progress REAL DEFAULT 0,
        status TEXT DEFAULT 'pending',
        create_time INTEGER
      )
    ''');

    // 6. 规则 SWR 零秒首帧高速缓存表
    await db.execute('''
      CREATE TABLE hk_rule_cache (
        cache_key TEXT PRIMARY KEY,
        rule_title TEXT NOT NULL,
        items_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS hk_favorites (
          id TEXT PRIMARY KEY,
          rule_title TEXT,
          title TEXT NOT NULL,
          detail_url TEXT NOT NULL,
          pic_url TEXT,
          create_time INTEGER
        )
      ''');
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS hk_downloads (
          id TEXT PRIMARY KEY,
          rule_title TEXT,
          series_title TEXT,
          episode_title TEXT,
          video_url TEXT,
          local_path TEXT,
          progress REAL DEFAULT 0,
          status TEXT DEFAULT 'pending',
          create_time INTEGER
        )
      ''');
    }
    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS hk_rule_cache (
          cache_key TEXT PRIMARY KEY,
          rule_title TEXT NOT NULL,
          items_json TEXT NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
    }
  }

  // ==========================================
  // --- 1. 规则 CRUD ---
  // ==========================================

  Future<List<HikerRule>> getAllRules() async {
    final db = await instance.database;
    final result = await db.query('hk_rules', orderBy: 'create_time DESC');
    return result.map((json) => HikerRule.fromMap(json)).toList();
  }

  Future<HikerRule?> getRuleByTitle(String title) async {
    final db = await instance.database;
    final maps = await db.query(
      'hk_rules',
      where: 'title = ?',
      whereArgs: [title],
    );
    if (maps.isNotEmpty) {
      return HikerRule.fromMap(maps.first);
    }
    return null;
  }

  Future<int> insertOrUpdateRule(HikerRule rule) async {
    final db = await instance.database;
    final map = rule.toMap();
    map['create_time'] = DateTime.now().millisecondsSinceEpoch;

    return await db.insert(
      'hk_rules',
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> deleteRule(String id) async {
    final db = await instance.database;
    return await db.delete(
      'hk_rules',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ==========================================
  // --- 2. 变量隔离存储 (移动端规范) ---
  // ==========================================

  Future<void> putVar(String key, String value) async {
    final db = await instance.database;
    await db.insert(
      'hk_storage',
      {
        'storage_key': key,
        'storage_value': value,
        'update_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getVar(String key) async {
    final db = await instance.database;
    final maps = await db.query(
      'hk_storage',
      where: 'storage_key = ?',
      whereArgs: [key],
    );
    if (maps.isNotEmpty) {
      return maps.first['storage_value'] as String?;
    }
    return null;
  }

  /// 获取指定前缀的所有变量 (用于 JS 沙箱快速预热缓存)
  Future<Map<String, String>> getVarsByPrefix(String prefix) async {
    final db = await instance.database;
    final maps = await db.query(
      'hk_storage',
      where: 'storage_key LIKE ?',
      whereArgs: ['$prefix%'],
    );
    final result = <String, String>{};
    for (final map in maps) {
      final k = map['storage_key'] as String?;
      final v = map['storage_value'] as String?;
      if (k != null && v != null) {
        result[k] = v;
      }
    }
    return result;
  }

  Future<void> clearVar(String key) async {
    final db = await instance.database;
    await db.delete(
      'hk_storage',
      where: 'storage_key = ?',
      whereArgs: [key],
    );
  }

  // ==========================================
  // --- 3. 影视播放足迹历史 ---
  // ==========================================

  Future<void> recordHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    int progress = 0,
    int duration = 0,
  }) async {
    final db = await instance.database;
    await db.insert(
      'hk_history',
      {
        'rule_title': ruleTitle,
        'series_title': seriesTitle,
        'episode_title': episodeTitle,
        'detail_url': detailUrl,
        'video_url': videoUrl,
        'pic_url': picUrl,
        'progress': progress,
        'duration': duration,
        'update_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getHistoryList({int limit = 50}) async {
    final db = await instance.database;
    return await db.query(
      'hk_history',
      orderBy: 'update_time DESC',
      limit: limit,
    );
  }

  Future<void> clearAllHistory() async {
    final db = await instance.database;
    await db.delete('hk_history');
  }

  // ==========================================
  // --- 4. 影视收藏与书签 ---
  // ==========================================

  Future<void> addFavorite({
    required String id,
    required String ruleTitle,
    required String title,
    required String detailUrl,
    String? picUrl,
  }) async {
    final db = await instance.database;
    await db.insert(
      'hk_favorites',
      {
        'id': id,
        'rule_title': ruleTitle,
        'title': title,
        'detail_url': detailUrl,
        'pic_url': picUrl,
        'create_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> isFavorite(String id) async {
    final db = await instance.database;
    final maps = await db.query(
      'hk_favorites',
      where: 'id = ?',
      whereArgs: [id],
    );
    return maps.isNotEmpty;
  }

  Future<void> removeFavorite(String id) async {
    final db = await instance.database;
    await db.delete(
      'hk_favorites',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> getAllFavorites() async {
    final db = await instance.database;
    return await db.query('hk_favorites', orderBy: 'create_time DESC');
  }

  // ==========================================
  // --- 5. 全端数据同步快照 (Export / Import) ---
  // ==========================================

  /// 导出全量数据快照 (用于 WebDAV 同步或局域网直连互传)
  Future<Map<String, dynamic>> exportSnapshot() async {
    final db = await instance.database;
    final rules = await db.query('hk_rules');
    final storage = await db.query('hk_storage');
    final history = await db.query('hk_history', orderBy: 'update_time DESC', limit: 200);
    final favorites = await db.query('hk_favorites');

    return {
      'version': 1,
      'exported_at': DateTime.now().millisecondsSinceEpoch,
      'rules': rules,
      'storage': storage,
      'history': history,
      'favorites': favorites,
    };
  }

  /// 导入数据快照并执行合并
  Future<void> importSnapshot(Map<String, dynamic> snapshot) async {
    final db = await instance.database;

    await db.transaction((txn) async {
      // 1. 合并规则 (replace)
      if (snapshot['rules'] is List) {
        for (final r in snapshot['rules']) {
          if (r is Map) {
            await txn.insert(
              'hk_rules',
              Map<String, dynamic>.from(r),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      // 2. 合并存储 (以更新时间较新者优先)
      if (snapshot['storage'] is List) {
        for (final s in snapshot['storage']) {
          if (s is Map && s['storage_key'] != null) {
            await txn.insert(
              'hk_storage',
              Map<String, dynamic>.from(s),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      // 3. 合并收藏
      if (snapshot['favorites'] is List) {
        for (final f in snapshot['favorites']) {
          if (f is Map && f['id'] != null) {
            await txn.insert(
              'hk_favorites',
              Map<String, dynamic>.from(f),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      // 4. 合并历史
      if (snapshot['history'] is List) {
        for (final h in snapshot['history']) {
          if (h is Map) {
            await txn.insert(
              'hk_history',
              Map<String, dynamic>.from(h),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      }
    });
  }

  // ==========================================
  // --- 5. 离线缓存下载 (hk_downloads) ---
  // ==========================================

  /// 新增离线下载任务
  Future<void> insertDownload(Map<String, dynamic> download) async {
    final db = await instance.database;
    await db.insert(
      'hk_downloads',
      download,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 更新下载进度与状态
  Future<void> updateDownloadProgress(
    String id,
    double progress,
    String status, {
    String? localPath,
  }) async {
    final db = await instance.database;
    final Map<String, dynamic> values = {
      'progress': progress,
      'status': status,
    };
    if (localPath != null) {
      values['local_path'] = localPath;
    }
    await db.update(
      'hk_downloads',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 更新下载状态
  Future<void> updateDownloadStatus(String id, String status) async {
    final db = await instance.database;
    await db.update(
      'hk_downloads',
      {'status': status},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 获取所有下载任务
  Future<List<Map<String, dynamic>>> getAllDownloads() async {
    final db = await instance.database;
    return await db.query(
      'hk_downloads',
      orderBy: 'create_time DESC',
    );
  }

  /// 根据 ID 获取下载任务
  Future<Map<String, dynamic>?> getDownloadById(String id) async {
    final db = await instance.database;
    final res = await db.query(
      'hk_downloads',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (res.isNotEmpty) return res.first;
    return null;
  }

  /// 根据剧集标题查询已加入的任务
  Future<List<Map<String, dynamic>>> getDownloadsBySeries(
    String ruleTitle,
    String seriesTitle,
  ) async {
    final db = await instance.database;
    return await db.query(
      'hk_downloads',
      where: 'rule_title = ? AND series_title = ?',
      whereArgs: [ruleTitle, seriesTitle],
      orderBy: 'create_time ASC',
    );
  }

  /// 删除单条下载任务
  Future<void> deleteDownload(String id) async {
    final db = await instance.database;
    await db.delete(
      'hk_downloads',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 清空已完成任务记录
  Future<void> clearCompletedDownloads() async {
    final db = await instance.database;
    await db.delete(
      'hk_downloads',
      where: 'status = ?',
      whereArgs: ['completed'],
    );
  }

  // ==========================================
  // --- 6. 规则 SWR 零秒首帧高速缓存 ---
  // ==========================================

  /// 保存规则执行结果快照 (用于 SWR 零秒首帧直出)
  Future<void> saveRuleCache(
    String cacheKey,
    String ruleTitle,
    String itemsJson,
  ) async {
    final db = await instance.database;
    await db.insert(
      'hk_rule_cache',
      {
        'cache_key': cacheKey,
        'rule_title': ruleTitle,
        'items_json': itemsJson,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 获取规则执行结果快照
  Future<Map<String, dynamic>?> getRuleCache(String cacheKey) async {
    final db = await instance.database;
    final res = await db.query(
      'hk_rule_cache',
      where: 'cache_key = ?',
      whereArgs: [cacheKey],
      limit: 1,
    );
    if (res.isNotEmpty) return res.first;
    return null;
  }

  /// 清除指定规则的快照缓存
  Future<void> clearRuleCache(String ruleTitle) async {
    final db = await instance.database;
    await db.delete(
      'hk_rule_cache',
      where: 'rule_title = ?',
      whereArgs: [ruleTitle],
    );
  }
}
