import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../domain/models/rule.dart';

/// 绉诲姩绔湰鍦版牳蹇?SQLite 鏁版嵁搴撲腑鏋?(鏀寔瑙勫垯銆侀殧绂诲彉閲忋€佸巻鍙茶褰曘€佹敹钘忓す涓庡叏绔悓姝ュ揩鐓?
class AppDatabase {
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;
  static bool _ffiInitialized = false;

  AppDatabase._init();

  /// 桌面平台 (Windows / Linux / macOS) 确保装配 FFI 数据库驱动引擎
  static void ensureFfiInitialized() {
    if (Platform.isWindows || Platform.isLinux) {
      if (!_ffiInitialized) {
        try {
          sqfliteFfiInit();
          databaseFactory = databaseFactoryFfi;
          _ffiInitialized = true;
        } catch (_) {}
      }
    }
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    _database = await _initDB('deepcloud_mobile.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    // 确保 FFI 引擎就绪
    ensureFfiInitialized();

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 7,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onOpen: (db) async {
        await _ensureTableColumns(db);
        try {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS hk_search_history (
              keyword TEXT PRIMARY KEY,
              search_time INTEGER
            )
          ''');
        } catch (_) {}
      },
    );
  }

  /// 自动对齐与自愈数据库表结构，确保任何缺失字段（如 type、class_name 等）无损补全
  static Future<void> _ensureTableColumns(Database db) async {
    try {
      final List<Map<String, dynamic>> columns =
          await db.rawQuery("PRAGMA table_info('hk_rules')");
      final existingCols =
          columns.map((c) => c['name']?.toString().toLowerCase()).toSet();

      const expectedCols = {
        'id': 'TEXT',
        'title': 'TEXT',
        'author': 'TEXT',
        'version': 'TEXT',
        'url': 'TEXT',
        'col_type': 'TEXT',
        'type': 'TEXT',
        'class_name': 'TEXT',
        'class_url': 'TEXT',
        'find_rule': 'TEXT',
        'search_url': 'TEXT',
        'search_find': 'TEXT',
        'detail_find_rule': 'TEXT',
        'sdetail_find_rule': 'TEXT',
        'preRule': 'TEXT',
        'pages': 'TEXT',
        'icon': 'TEXT',
        'rule_group': "TEXT DEFAULT '默认'",
        'ua': 'TEXT',
        'source_json': 'TEXT',
        'create_time': 'INTEGER',
      };

      for (final entry in expectedCols.entries) {
        if (!existingCols.contains(entry.key.toLowerCase())) {
          try {
            await db.execute('ALTER TABLE hk_rules ADD COLUMN "${entry.key}" ${entry.value}');
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future _createDB(Database db, int version) async {
    // 1. 灏忕▼搴忚鍒欒〃 (瀵归綈娴烽様 ArticleListRule 涓?DeepCloud 妗岄潰绔?
    await db.execute('''
      CREATE TABLE hk_rules (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL UNIQUE,
        author TEXT,
        version TEXT,
        url TEXT,
        col_type TEXT,
        type TEXT,
        class_name TEXT,
        class_url TEXT,
        find_rule TEXT,
        search_url TEXT,
        search_find TEXT,
        detail_find_rule TEXT,
        sdetail_find_rule TEXT,
        preRule TEXT,
        pages TEXT,
        icon TEXT,
        rule_group TEXT DEFAULT '榛樿',
        ua TEXT,
        source_json TEXT,
        create_time INTEGER
      )
    ''');

    // 2. 瑙勫垯鍙橀噺瀛樺偍琛?(绉诲姩绔?title + "@" + key 寮哄墠缂€鐗╃悊闅旂)
    await db.execute('''
      CREATE TABLE hk_storage (
        storage_key TEXT PRIMARY KEY,
        storage_value TEXT,
        update_time INTEGER
      )
    ''');

    // 3. 褰辫鎾斁瓒宠抗鍘嗗彶琛?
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

    // 4. 褰辫鏀惰棌涓庝功绛捐〃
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

    // 5. 绂荤嚎缂撳瓨涓嬭浇浠诲姟琛?(鑴辨満鑷不)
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

    // 6. 瑙勫垯 SWR 闆剁棣栧抚楂橀€熺紦瀛樿〃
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
    if (oldVersion < 5) {
      try {
        await db.execute('ALTER TABLE hk_rules ADD COLUMN class_name TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE hk_rules ADD COLUMN class_url TEXT');
      } catch (_) {}
    }
    if (oldVersion < 6) {
      try {
        await db.execute('ALTER TABLE hk_rules ADD COLUMN type TEXT');
      } catch (_) {}
    }
    if (oldVersion < 7) {
      await _ensureTableColumns(db);
    }
  }

  // ==========================================
  // --- 1. 规则 CRUD ---
  // ==========================================
  static final Map<String, HikerRule> _titleRuleCache = {};

  static HikerRule? getCachedRuleByTitle(String title) => _titleRuleCache[title];

  Future<List<HikerRule>> getAllRules() async {
    final db = await instance.database;
    final result = await db.query('hk_rules', orderBy: 'create_time DESC');
    final list = result.map((json) => HikerRule.fromMap(json)).toList();
    for (final r in list) {
      _titleRuleCache[r.title] = r;
    }
    return list;
  }

  Future<HikerRule?> getRuleByTitle(String title) async {
    if (_titleRuleCache.containsKey(title)) {
      return _titleRuleCache[title];
    }
    final db = await instance.database;
    final maps = await db.query(
      'hk_rules',
      where: 'title = ?',
      whereArgs: [title],
    );
    if (maps.isNotEmpty) {
      final rule = HikerRule.fromMap(maps.first);
      _titleRuleCache[title] = rule;
      return rule;
    }
    return null;
  }

  Future<int> insertOrUpdateRule(HikerRule rule) async {
    _titleRuleCache[rule.title] = rule;
    final db = await instance.database;
    // 写入前主动进行字段健康检测与自愈，杜绝字段缺失异常
    await _ensureTableColumns(db);

    final map = rule.toMap();
    map['create_time'] = DateTime.now().millisecondsSinceEpoch;

    try {
      return await db.insert(
        'hk_rules',
        map,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      final errStr = e.toString();
      final match = RegExp(r'table hk_rules has no column named (\w+)').firstMatch(errStr);
      if (match != null) {
        final missingCol = match.group(1);
        try {
          await db.execute('ALTER TABLE hk_rules ADD COLUMN "' + missingCol! + '" TEXT');
          return await db.insert(
            'hk_rules',
            map,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<int> deleteRule(String id) async {
    final db = await instance.database;
    return await db.delete(
      'hk_rules',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 持久化记录用户当前活跃选中的小程序规则 ID
  Future<void> setActiveRuleId(String ruleId) async {
    await putVar('__system_active_rule_id__', ruleId);
  }

  /// 获取当前活跃选中的小程序规则 ID
  Future<String?> getActiveRuleId() async {
    return await getVar('__system_active_rule_id__');
  }

  // ==========================================
  // --- 2. 鍙橀噺闅旂瀛樺偍 (绉诲姩绔鑼? ---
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

  /// 鑾峰彇鎸囧畾鍓嶇紑鐨勬墍鏈夊彉閲?(鐢ㄤ簬 JS 娌欑蹇€熼鐑紦瀛?
  Future<Map<String, String>> getVarsByPrefix(String prefix) async {
    final db = await database;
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
  // --- 3. 褰辫鎾斁瓒宠抗鍘嗗彶 ---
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

  /// 兼容别名方法 (小说/漫画/听书历史足迹记录)
  Future<void> addHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    int progress = 0,
    int duration = 0,
  }) => recordHistory(
    ruleTitle: ruleTitle,
    seriesTitle: seriesTitle,
    episodeTitle: episodeTitle,
    detailUrl: detailUrl,
    videoUrl: videoUrl,
    picUrl: picUrl,
    progress: progress,
    duration: duration,
  );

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
  // --- 4. 褰辫鏀惰棌涓庝功绛?---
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
  // --- 5. 鍏ㄧ鏁版嵁鍚屾蹇収 (Export / Import) ---
  // ==========================================

  /// 瀵煎嚭鍏ㄩ噺鏁版嵁蹇収 (鐢ㄤ簬 WebDAV 鍚屾鎴栧眬鍩熺綉鐩磋繛浜掍紶)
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

  /// 瀵煎叆鏁版嵁蹇収骞舵墽琛屽悎骞?
  Future<void> importSnapshot(Map<String, dynamic> snapshot) async {
    final db = await instance.database;

    await db.transaction((txn) async {
      // 1. 鍚堝苟瑙勫垯 (replace)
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

      // 2. 鍚堝苟瀛樺偍 (浠ユ洿鏂版椂闂磋緝鏂拌€呬紭鍏?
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

      // 3. 鍚堝苟鏀惰棌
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

      // 4. 鍚堝苟鍘嗗彶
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
  // --- 5. 绂荤嚎缂撳瓨涓嬭浇 (hk_downloads) ---
  // ==========================================

  /// 鏂板绂荤嚎涓嬭浇浠诲姟
  Future<void> insertDownload(Map<String, dynamic> download) async {
    final db = await instance.database;
    await db.insert(
      'hk_downloads',
      download,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 鏇存柊涓嬭浇杩涘害涓庣姸鎬?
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

  /// 鏇存柊涓嬭浇鐘舵€?
  Future<void> updateDownloadStatus(String id, String status) async {
    final db = await instance.database;
    await db.update(
      'hk_downloads',
      {'status': status},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 鑾峰彇鎵€鏈変笅杞戒换鍔?
  Future<List<Map<String, dynamic>>> getAllDownloads() async {
    final db = await instance.database;
    return await db.query(
      'hk_downloads',
      orderBy: 'create_time DESC',
    );
  }

  /// 鏍规嵁 ID 鑾峰彇涓嬭浇浠诲姟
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

  /// 鏍规嵁鍓ч泦鏍囬鏌ヨ宸插姞鍏ョ殑浠诲姟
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

  /// 鍒犻櫎鍗曟潯涓嬭浇浠诲姟
  Future<void> deleteDownload(String id) async {
    final db = await instance.database;
    await db.delete(
      'hk_downloads',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 娓呯┖宸插畬鎴愪换鍔¤褰?
  Future<void> clearCompletedDownloads() async {
    final db = await instance.database;
    await db.delete(
      'hk_downloads',
      where: 'status = ?',
      whereArgs: ['completed'],
    );
  }

  // ==========================================
  // --- 6. 瑙勫垯 SWR 闆剁棣栧抚楂橀€熺紦瀛?---
  // ==========================================

  /// 淇濆瓨瑙勫垯鎵ц缁撴灉蹇収 (鐢ㄤ簬 SWR 闆剁棣栧抚鐩村嚭)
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

  /// 鑾峰彇瑙勫垯鎵ц缁撴灉蹇収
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

  // ==========================================
  // --- 7. 搜索历史足迹持久化 ---
  // ==========================================

  Future<void> addSearchHistory(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    final db = await instance.database;
    await db.insert(
      'hk_search_history',
      {
        'keyword': clean,
        'search_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<String>> getSearchHistory({int limit = 25}) async {
    final db = await instance.database;
    final res = await db.query(
      'hk_search_history',
      orderBy: 'search_time DESC',
      limit: limit,
    );
    return res.map((e) => e['keyword'] as String).toList();
  }

  Future<void> clearSearchHistory() async {
    final db = await instance.database;
    await db.delete('hk_search_history');
  }

  Future<void> removeSearchHistory(String keyword) async {
    final db = await instance.database;
    await db.delete(
      'hk_search_history',
      where: 'keyword = ?',
      whereArgs: [keyword],
    );
  }

  // ==========================================
  // --- 8. 视频断点续播查询 ---
  // ==========================================

  Future<int?> getPlaybackProgress(String videoUrl) async {
    if (videoUrl.isEmpty) return null;
    final db = await instance.database;
    final res = await db.query(
      'hk_history',
      columns: ['progress', 'duration'],
      where: 'video_url = ?',
      whereArgs: [videoUrl],
      orderBy: 'update_time DESC',
      limit: 1,
    );
    if (res.isNotEmpty) {
      final p = res.first['progress'] as int?;
      if (p != null && p > 3) return p;
    }
    return null;
  }
}
