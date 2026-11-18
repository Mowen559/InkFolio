import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show sqfliteFfiInit, databaseFactoryFfi;
import '../../domain/models/rule.dart';
import '../../domain/models/rule_source.dart';
import 'favorite_history_dao.dart';
import 'rule_dao.dart';
import 'variable_dao.dart';

export 'favorite_history_dao.dart';
export 'rule_dao.dart';
export 'variable_dao.dart';

/// 移动端本地核心 SQLite 数据库中枢门面 (AppDatabase Facade)
/// 组装协调底层 SQLite 实例并向外提供统一数据访问接口
class AppDatabase {
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;
  static bool _ffiInitialized = false;

  /// 用户历史/收藏变更回调（用于登录且已配置 WebDAV 时异步防抖推送）
  void Function()? onUserDataChanged;

  late final VariableDao variableDao;
  late final FavoriteHistoryDao favoriteHistoryDao;
  late final RuleDao ruleDao;

  AppDatabase._init() {
    variableDao = VariableDao(
      () => database,
      onUserDataChanged: () => onUserDataChanged?.call(),
    );
    favoriteHistoryDao = FavoriteHistoryDao(
      () => database,
      onUserDataChanged: () => onUserDataChanged?.call(),
    );
    ruleDao = RuleDao(
      () => database,
      ensureTableColumns: ensureTableColumns,
      putVar: variableDao.putVar,
      getVar: variableDao.getVar,
    );
  }

  /// 供单元测试注入隔离的内存数据库或 Mock (避免多测试并发产生文件锁)
  void setDatabaseForTesting(Database? db) {
    _database = db;
  }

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
    ensureFfiInitialized();
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 7,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onOpen: (db) async {
        await ensureTableColumns(db);
        try {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS hk_search_history (
              keyword TEXT PRIMARY KEY,
              search_time INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS hk_rule_sources (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              url TEXT NOT NULL,
              description TEXT,
              is_active INTEGER DEFAULT 0,
              created_at INTEGER
            )
          ''');
        } catch (_) {}
      },
    );
  }

  /// 自动对齐与自愈数据库表结构，确保任何缺失字段无损补全
  static Future<void> ensureTableColumns(Database db) async {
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
            await db.execute(
                'ALTER TABLE hk_rules ADD COLUMN "${entry.key}" ${entry.value}');
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future _createDB(Database db, int version) async {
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
        rule_group TEXT DEFAULT '默认',
        ua TEXT,
        source_json TEXT,
        create_time INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE hk_storage (
        storage_key TEXT PRIMARY KEY,
        storage_value TEXT,
        update_time INTEGER
      )
    ''');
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
      await ensureTableColumns(db);
    }
  }

  // ==========================================
  // --- 1. 规则门面委托 (RuleDao) ---
  // ==========================================

  static HikerRule? getCachedRuleByTitle(String title) =>
      RuleDao.getCachedRuleByTitle(title);

  static void clearMemoryRuleCache() => RuleDao.clearMemoryRuleCache();

  static const List<String> builtinStandardGroups =
      RuleDao.builtinStandardGroups;

  Future<List<HikerRule>> getAllRules() => ruleDao.getAllRules();

  Future<HikerRule?> getRuleByTitle(String title) =>
      ruleDao.getRuleByTitle(title);

  Future<int> insertOrUpdateRule(HikerRule rule) =>
      ruleDao.insertOrUpdateRule(rule);

  Future<int> deleteRule(String id) => ruleDao.deleteRule(id);

  Future<void> setActiveRuleId(String ruleId) =>
      ruleDao.setActiveRuleId(ruleId);

  Future<String?> getActiveRuleId() => ruleDao.getActiveRuleId();

  Future<int> updateRuleGroup(String ruleId, String newGroup) =>
      ruleDao.updateRuleGroup(ruleId, newGroup);

  Future<List<String>> getCustomRuleGroups() => ruleDao.getCustomRuleGroups();

  Future<bool> addCustomRuleGroup(String groupName) =>
      ruleDao.addCustomRuleGroup(groupName);

  Future<bool> deleteCustomRuleGroup(String groupName) =>
      ruleDao.deleteCustomRuleGroup(groupName);

  Future<List<String>> getAllRuleGroups() => ruleDao.getAllRuleGroups();

  Future<void> saveRuleCache(
          String cacheKey, String ruleTitle, String itemsJson) =>
      ruleDao.saveRuleCache(cacheKey, ruleTitle, itemsJson);

  Future<Map<String, dynamic>?> getRuleCache(String cacheKey) =>
      ruleDao.getRuleCache(cacheKey);

  Future<void> clearRuleCache(String ruleTitle) =>
      ruleDao.clearRuleCache(ruleTitle);

  Future<List<RuleSource>> getRuleSources() => ruleDao.getRuleSources();

  Future<RuleSource?> getActiveRuleSource() => ruleDao.getActiveRuleSource();

  Future<void> addRuleSource(RuleSource source) =>
      ruleDao.addRuleSource(source);

  Future<void> updateRuleSource(RuleSource source) =>
      ruleDao.updateRuleSource(source);

  Future<void> deleteRuleSource(String id) => ruleDao.deleteRuleSource(id);

  Future<void> setActiveRuleSource(String id) =>
      ruleDao.setActiveRuleSource(id);

  Future<void> clearAllRuleSources() => ruleDao.clearAllRuleSources();

  // ==========================================
  // --- 2. 变量隔离存储门面委托 (VariableDao) ---
  // ==========================================

  Future<void> putVar(String key, String value) =>
      variableDao.putVar(key, value);

  Future<String?> getVar(String key) => variableDao.getVar(key);

  Future<Map<String, String>> getVarsByPrefix(String prefix) =>
      variableDao.getVarsByPrefix(prefix);

  Future<Map<String, String>> getAllVars() => variableDao.getAllVars();

  Future<void> clearVar(String key) => variableDao.clearVar(key);

  Future<void> clearVarsByPrefix(String prefix) =>
      variableDao.clearVarsByPrefix(prefix);

  // ==========================================
  // --- 3. 历史足迹、收藏、下载与搜索门面委托 (FavoriteHistoryDao) ---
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
  }) =>
      favoriteHistoryDao.recordHistory(
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUrl,
        videoUrl: videoUrl,
        picUrl: picUrl,
        progress: progress,
        duration: duration,
      );

  Future<void> addHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    int progress = 0,
    int duration = 0,
  }) =>
      favoriteHistoryDao.addHistory(
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUrl,
        videoUrl: videoUrl,
        picUrl: picUrl,
        progress: progress,
        duration: duration,
      );

  Future<List<Map<String, dynamic>>> getHistoryList({int limit = 50}) =>
      favoriteHistoryDao.getHistoryList(limit: limit);

  Future<void> clearAllHistory() => favoriteHistoryDao.clearAllHistory();

  Future<void> addFavorite({
    required String id,
    required String ruleTitle,
    required String title,
    required String detailUrl,
    String? picUrl,
  }) =>
      favoriteHistoryDao.addFavorite(
        id: id,
        ruleTitle: ruleTitle,
        title: title,
        detailUrl: detailUrl,
        picUrl: picUrl,
      );

  Future<bool> isFavorite(String id) => favoriteHistoryDao.isFavorite(id);

  Future<void> removeFavorite(String id) =>
      favoriteHistoryDao.removeFavorite(id);

  Future<List<Map<String, dynamic>>> getAllFavorites() =>
      favoriteHistoryDao.getAllFavorites();

  Future<int?> getPlaybackProgress(
    String videoUrl, {
    String? detailUrl,
    String? episodeTitle,
  }) =>
      favoriteHistoryDao.getPlaybackProgress(
        videoUrl,
        detailUrl: detailUrl,
        episodeTitle: episodeTitle,
      );

  Future<void> insertDownload(Map<String, dynamic> download) =>
      favoriteHistoryDao.insertDownload(download);

  Future<void> updateDownloadProgress(
    String id,
    double progress,
    String status, {
    String? localPath,
  }) =>
      favoriteHistoryDao.updateDownloadProgress(
        id,
        progress,
        status,
        localPath: localPath,
      );

  Future<void> updateDownloadStatus(String id, String status) =>
      favoriteHistoryDao.updateDownloadStatus(id, status);

  Future<List<Map<String, dynamic>>> getAllDownloads() =>
      favoriteHistoryDao.getAllDownloads();

  Future<Map<String, dynamic>?> getDownloadById(String id) =>
      favoriteHistoryDao.getDownloadById(id);

  Future<List<Map<String, dynamic>>> getDownloadsBySeries(
          String ruleTitle, String seriesTitle) =>
      favoriteHistoryDao.getDownloadsBySeries(ruleTitle, seriesTitle);

  Future<void> deleteDownload(String id) =>
      favoriteHistoryDao.deleteDownload(id);

  Future<void> clearCompletedDownloads() =>
      favoriteHistoryDao.clearCompletedDownloads();

  Future<void> addSearchHistory(String keyword) =>
      favoriteHistoryDao.addSearchHistory(keyword);

  Future<List<String>> getSearchHistory({int limit = 25}) =>
      favoriteHistoryDao.getSearchHistory(limit: limit);

  Future<void> clearSearchHistory() => favoriteHistoryDao.clearSearchHistory();

  Future<void> removeSearchHistory(String keyword) =>
      favoriteHistoryDao.removeSearchHistory(keyword);

  // ==========================================
  // --- 4. 全端数据同步快照 (Export / Import) ---
  // ==========================================

  Future<Map<String, dynamic>> exportSnapshot() async {
    final db = await database;
    final rules = await db.query('hk_rules');
    final storage = await db.query('hk_storage');
    final history =
        await db.query('hk_history', orderBy: 'update_time DESC', limit: 200);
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

  Future<void> importSnapshot(Map<String, dynamic> snapshot) async {
    final db = await database;
    await db.transaction((txn) async {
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
}
