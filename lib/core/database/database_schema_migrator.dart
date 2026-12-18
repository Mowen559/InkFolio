import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../config/app_directory_resolver.dart';

/// 数据库路径解析、建表、多版本升级与表结构自愈迁移器
class DatabaseSchemaMigrator {
  static Set<String>? cachedRuleColumns;

  static const Map<String, String> _expectedRuleColumns = {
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
    'updated_at': 'INTEGER DEFAULT 0',
    'is_deleted': 'INTEGER DEFAULT 0',
    'device_id': "TEXT DEFAULT ''",
  };

  static const Map<String, String> _syncAuditColumns = {
    'updated_at': 'INTEGER DEFAULT 0',
    'is_deleted': 'INTEGER DEFAULT 0',
    'device_id': "TEXT DEFAULT ''",
  };

  static const Map<String, String> _expectedHistoryColumns = {
    'media_type': "TEXT DEFAULT ''",
    'source_url': "TEXT DEFAULT ''",
    'extra_json': "TEXT DEFAULT ''",
  };

  static const Map<String, String> _expectedDownloadColumns = {
    'media_type': "TEXT DEFAULT 'video'",
    'total_bytes': 'INTEGER DEFAULT 0',
    'headers_json': "TEXT DEFAULT ''",
    'error_message': "TEXT DEFAULT ''",
    'meta_json': "TEXT DEFAULT ''",
  };

  /// 解析桌面与移动端数据库文件路径（支持桌面端历史开发库无感迁移）
  static Future<String> resolveDatabaseFilePath(String filePath) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        final supportDir = await AppDirectoryResolver.resolveSupportDirectory();
        final dbDir = Directory(join(supportDir.path, 'databases'));
        if (!dbDir.existsSync()) {
          dbDir.createSync(recursive: true);
        }
        final targetPath = join(dbDir.path, filePath);
        Directory? legacyAppSupport;
        try {
          legacyAppSupport = await getApplicationSupportDirectory();
        } catch (_) {}
        _migrateDevDatabaseIfNeeded(filePath, targetPath,
            legacySupportDir: legacyAppSupport);
        return targetPath;
      } catch (e) {
        debugPrint('[AppDatabase] 获取桌面支持目录失败，回退默认路径: $e');
      }
    }
    final dbPath = await getDatabasesPath();
    return join(dbPath, filePath);
  }

  static void _migrateDevDatabaseIfNeeded(String filePath, String targetPath,
      {Directory? legacySupportDir}) {
    final targetFile = File(targetPath);
    final targetSize = targetFile.existsSync() ? targetFile.lengthSync() : 0;
    // 严格防覆盖：仅当目标库完全不存在或为空文件时才执行首次历史/旧 AppSupport 库迁移，绝不覆盖含登录凭据的已有库
    if (targetFile.existsSync() && targetSize > 0) return;

    final candidates = [
      if (legacySupportDir != null)
        File(join(legacySupportDir.path, 'databases', filePath)),
      File(join(Directory.current.path, 'build', 'windows', 'x64', 'runner',
          'Debug', '.dart_tool', 'sqflite_common_ffi', 'databases', filePath)),
      File(join(Directory.current.path, '.dart_tool', 'sqflite_common_ffi',
          'databases', filePath)),
      File(join(
          Directory.current.path,
          'deepcloud-client',
          'build',
          'windows',
          'x64',
          'runner',
          'Debug',
          '.dart_tool',
          'sqflite_common_ffi',
          'databases',
          filePath)),
      File(join(Directory.current.path, 'deepcloud-client', '.dart_tool',
          'sqflite_common_ffi', 'databases', filePath)),
    ];
    File? bestCandidate;
    int bestSize = targetSize;
    for (final c in candidates) {
      if (c.path == targetPath) continue;
      if (c.existsSync() && c.lengthSync() > bestSize) {
        bestCandidate = c;
        bestSize = c.lengthSync();
      }
    }
    if (bestCandidate != null) {
      debugPrint(
          '[AppDatabase] 检测到历史数据库 (${bestCandidate.path}, $bestSize 字节)，自动迁移导入...');
      try {
        bestCandidate.copySync(targetPath);
        for (final suffix in const ['-wal', '-shm']) {
          final aux = File('${bestCandidate.path}$suffix');
          if (aux.existsSync()) aux.copySync('$targetPath$suffix');
        }
      } catch (e) {
        debugPrint('[AppDatabase] 数据库迁移复制异常: $e');
      }
    }
  }

  /// 打开数据库时的常规配置与辅助表自愈
  static Future<void> onOpen(Database db) async {
    try {
      await db.execute('PRAGMA journal_mode = WAL;');
      await db.execute('PRAGMA busy_timeout = 5000;');
      await db.execute('PRAGMA synchronous = NORMAL;');
      await db.execute('PRAGMA temp_store = MEMORY;');
      await db.execute('PRAGMA cache_size = -16384;');
      await db.execute('PRAGMA mmap_size = 67108864;');
    } catch (_) {}
    await ensureTableColumns(db);
    await createAuxiliaryTables(db);
    await ensureIndexes(db);
  }

  /// 为高频查询列补齐二级索引，消除全表扫描与临时排序
  static Future<void> ensureIndexes(Database db) async {
    const indexSqls = <String>[
      'CREATE INDEX IF NOT EXISTS idx_hk_rules_create_time ON hk_rules(create_time DESC)',
      'CREATE INDEX IF NOT EXISTS idx_hk_rules_group ON hk_rules(rule_group)',
      'CREATE INDEX IF NOT EXISTS idx_hk_rules_type ON hk_rules(type)',
      'CREATE INDEX IF NOT EXISTS idx_hk_rules_sync_state ON hk_rules(is_deleted, updated_at)',
      'CREATE INDEX IF NOT EXISTS idx_hk_rule_cache_title ON hk_rule_cache(rule_title)',
      'CREATE INDEX IF NOT EXISTS idx_hk_history_rule_time ON hk_history(rule_title, update_time DESC)',
      'CREATE INDEX IF NOT EXISTS idx_hk_history_update_id ON hk_history(update_time DESC, id DESC)',
      'CREATE INDEX IF NOT EXISTS idx_hk_downloads_status_time ON hk_downloads(status, create_time DESC)',
    ];
    for (final sql in indexSqls) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
  }

  /// 确保运行时缓存、搜索历史与订阅源表就绪
  static Future<void> createAuxiliaryTables(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS hk_rule_cache (
          cache_key TEXT PRIMARY KEY,
          rule_title TEXT NOT NULL,
          items_json TEXT NOT NULL,
          updated_at INTEGER NOT NULL,
          fingerprint TEXT
        )
      ''');
      try {
        await db
            .execute('ALTER TABLE hk_rule_cache ADD COLUMN fingerprint TEXT;');
      } catch (_) {}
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
  }

  /// 自动对齐与自愈数据库表结构，确保缺失字段无损补全
  static Future<void> ensureTableColumns(Database db) async {
    try {
      final columns = await db.rawQuery('PRAGMA table_info(hk_rules)');
      final existingCols =
          columns.map((c) => c['name']?.toString().toLowerCase()).toSet();
      cachedRuleColumns =
          columns.map((c) => c['name']?.toString()).whereType<String>().toSet();

      for (final entry in _expectedRuleColumns.entries) {
        if (!existingCols.contains(entry.key.toLowerCase())) {
          try {
            await db.execute(
                'ALTER TABLE hk_rules ADD COLUMN "${entry.key}" ${entry.value}');
            cachedRuleColumns?.add(entry.key);
          } catch (_) {}
        }
      }

      for (final table in const [
        'hk_history',
        'hk_favorites',
        'hk_storage',
        'hk_rule_sources'
      ]) {
        await _ensureMissingColumns(db, table, _syncAuditColumns);
      }
      await _ensureMissingColumns(db, 'hk_history', _expectedHistoryColumns);
      await _ensureMissingColumns(db, 'hk_downloads', _expectedDownloadColumns);

      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS hk_sync_tombstones (
            id TEXT PRIMARY KEY,
            table_name TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            entity_title TEXT DEFAULT '',
            deleted_at INTEGER NOT NULL,
            device_id TEXT DEFAULT ''
          )
        ''');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_tombstone_time ON hk_sync_tombstones(deleted_at)');
      } catch (_) {}
    } catch (_) {}
  }

  static Future<void> _ensureMissingColumns(
    Database db,
    String table,
    Map<String, String> expected,
  ) async {
    try {
      final cols = await db.rawQuery('PRAGMA table_info($table)');
      final existing =
          cols.map((c) => c['name']?.toString().toLowerCase()).toSet();
      for (final entry in expected.entries) {
        if (!existing.contains(entry.key.toLowerCase())) {
          try {
            await db.execute(
                'ALTER TABLE $table ADD COLUMN "${entry.key}" ${entry.value}');
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 初始化全量核心表结构
  static Future<void> createDB(Database db, int version) async {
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
        media_type TEXT DEFAULT '',
        source_url TEXT DEFAULT '',
        extra_json TEXT DEFAULT '',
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
        media_type TEXT DEFAULT 'video',
        total_bytes INTEGER DEFAULT 0,
        headers_json TEXT DEFAULT '',
        error_message TEXT DEFAULT '',
        meta_json TEXT DEFAULT '',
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
        updated_at INTEGER NOT NULL,
        fingerprint TEXT
      )
    ''');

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
        created_at INTEGER,
        updated_at INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        device_id TEXT DEFAULT ''
      )
    ''');
  }

  /// 数据库版本渐进升级迁移
  static Future<void> onUpgrade(
      Database db, int oldVersion, int newVersion) async {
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
    if (oldVersion < 8) {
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
    }
    if (oldVersion < 9) {
      await ensureTableColumns(db);
    }
  }

  /// 主动将 SQLite WAL 日志合并回主库并按需截断 -wal，降低强杀/断电丢数风险
  static Future<void> checkpointWal(Database db, {bool truncate = true}) async {
    final mode = truncate ? 'TRUNCATE' : 'PASSIVE';
    try {
      await db.rawQuery('PRAGMA wal_checkpoint($mode)');
    } catch (e) {
      debugPrint('[AppDatabase] WAL checkpoint($mode) 忽略: $e');
    }
  }
}
