import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;
import 'package:synchronized/synchronized.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_source.dart';
import '../engine/builtin_meta_templates.dart';
import '../engine/sandbox/hiker_storage_bridge.dart';
import '../sync/sync_models.dart';

/// 绉诲姩绔湰鍦版牳蹇?SQLite 鏁版嵁搴撲腑鏋?(鏀寔瑙勫垯銆侀殧绂诲彉閲忋€佸巻鍙茶褰曘€佹敹钘忓す涓庡叏绔悓姝ュ揩鐓?
class AppDatabase {
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;
  static bool _ffiInitialized = false;

  /// 全局数据库操作互斥锁 (解决 Windows FFI 环境下多协程/多沙箱并发访问 native C 句柄产生 SQLITE_MISUSE (21))
  final Lock _dbLock = Lock(reentrant: true);

  /// 供外部共享调用安全的数据库同步门禁
  Future<T> withLock<T>(Future<T> Function() action) => _dbLock.synchronized(action);

  /// 用户历史/收藏变更回调（用于登录且已配置 WebDAV 时异步防抖推送）
  void Function()? onUserDataChanged;

  AppDatabase._init();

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

  /// 标记数据库句柄失效并强制重置，彻底重连底层 SQLite 原生句柄 (应对 Windows FFI 偶发 SQLITE_MISUSE (21))
  static Future<void> invalidateAndResetDatabase() async {
    final oldDb = _database;
    _database = null;
    _cachedRuleColumns = null;
    if (oldDb != null && oldDb.isOpen) {
      try {
        await oldDb.close();
      } catch (_) {}
    }
  }

  /// 统一的高阶自愈数据库执行器：
  /// 1. 全局互斥锁门禁，避免多协程/沙箱并发冲突
  /// 2. 捕获底层 SQLITE_MISUSE (21) 时，自动重置连接并秒级重连重试一次
  Future<T> runWithDb<T>(Future<T> Function(Database db) action) async {
    return _dbLock.synchronized(() async {
      try {
        final db = await database;
        return await action(db);
      } catch (e) {
        if (_isMisuseException(e)) {
          debugPrint('[AppDatabase] 检测到底层 SQLite 原生句柄失效 (SQLITE_MISUSE 21)，正在自愈重连并自动重试...');
          await invalidateAndResetDatabase();
          final freshDb = await database;
          return await action(freshDb);
        }
        rethrow;
      }
    });
  }

  static bool _isMisuseException(dynamic e) {
    final s = e.toString();
    return s.contains('sqlite_error: 21') ||
        s.contains('SqliteException(21)') ||
        s.contains('bad parameter or other API misuse');
  }

  Completer<Database>? _openCompleter;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    if (_openCompleter != null && !_openCompleter!.isCompleted) {
      return _openCompleter!.future;
    }

    final completer = Completer<Database>();
    _openCompleter = completer;

    try {
      _database = await _initDB('deepcloud_mobile.db');
      completer.complete(_database!);
      return _database!;
    } catch (e, st) {
      completer.completeError(e, st);
      rethrow;
    } finally {
      _openCompleter = null;
    }
  }

  Future<String> _resolveDatabaseFilePath(String filePath) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        final supportDir = await getApplicationSupportDirectory();
        final dbDir = Directory(join(supportDir.path, 'databases'));
        if (!dbDir.existsSync()) {
          dbDir.createSync(recursive: true);
        }
        final targetPath = join(dbDir.path, filePath);
        final targetFile = File(targetPath);

        // 平滑合并迁移：若目标数据库不存在或数据极少，检测开发环境候选数据库并无感迁移
        final targetSize = targetFile.existsSync() ? targetFile.lengthSync() : 0;
        if (targetSize < 200 * 1024) {
          final candidates = [
            File(join(Directory.current.path, 'build', 'windows', 'x64', 'runner', 'Debug', '.dart_tool', 'sqflite_common_ffi', 'databases', filePath)),
            File(join(Directory.current.path, '.dart_tool', 'sqflite_common_ffi', 'databases', filePath)),
            File(join(Directory.current.path, 'deepcloud-client', 'build', 'windows', 'x64', 'runner', 'Debug', '.dart_tool', 'sqflite_common_ffi', 'databases', filePath)),
            File(join(Directory.current.path, 'deepcloud-client', '.dart_tool', 'sqflite_common_ffi', 'databases', filePath)),
          ];
          File? bestCandidate;
          int bestSize = targetSize;
          for (final c in candidates) {
            if (c.existsSync() && c.lengthSync() > bestSize) {
              bestCandidate = c;
              bestSize = c.lengthSync();
            }
          }
          if (bestCandidate != null) {
            debugPrint('[AppDatabase] 检测到历史数据库 (${bestCandidate.path}, $bestSize 字节)，自动迁移导入...');
            try {
              bestCandidate.copySync(targetPath);
            } catch (e) {
              debugPrint('[AppDatabase] 数据库迁移复制异常: $e');
            }
          }
        }
        return targetPath;
      } catch (e) {
        debugPrint('[AppDatabase] 获取桌面支持目录失败，回退默认路径: $e');
      }
    }
    final dbPath = await getDatabasesPath();
    return join(dbPath, filePath);
  }

  Future<Database> _initDB(String filePath) async {
    // 确保 FFI 引擎就绪
    ensureFfiInitialized();

    final path = await _resolveDatabaseFilePath(filePath);

    return await openDatabase(
      path,
      version: 8,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onOpen: (db) async {
        try {
          await db.execute('PRAGMA journal_mode = WAL;');
          await db.execute('PRAGMA busy_timeout = 5000;');
          await db.execute('PRAGMA synchronous = NORMAL;');
        } catch (_) {}
        await _ensureTableColumns(db);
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
            await db.execute('ALTER TABLE hk_rule_cache ADD COLUMN fingerprint TEXT;');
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
      },
    );
  }

  static Set<String>? _cachedRuleColumns;

  /// 自动对齐与自愈数据库表结构，确保任何缺失字段（如 type、class_name 等）无损补全
  static Future<void> _ensureTableColumns(Database db) async {
    try {
      // 1. hk_rules 表扩展
      final List<Map<String, dynamic>> columns =
          await db.rawQuery('PRAGMA table_info(hk_rules)');
      final existingCols =
          columns.map((c) => c['name']?.toString().toLowerCase()).toSet();
      _cachedRuleColumns = columns
          .map((c) => c['name']?.toString())
          .whereType<String>()
          .toSet();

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
        'updated_at': 'INTEGER DEFAULT 0',
        'is_deleted': 'INTEGER DEFAULT 0',
        'device_id': "TEXT DEFAULT ''",
      };

      for (final entry in expectedCols.entries) {
        if (!existingCols.contains(entry.key.toLowerCase())) {
          try {
            await db.execute('ALTER TABLE hk_rules ADD COLUMN "${entry.key}" ${entry.value}');
            _cachedRuleColumns?.add(entry.key);
          } catch (_) {}
        }
      }

      // 2. hk_history 增量字段扩展
      try {
        final List<Map<String, dynamic>> histCols =
            await db.rawQuery('PRAGMA table_info(hk_history)');
        final existingHistCols =
            histCols.map((c) => c['name']?.toString().toLowerCase()).toSet();
        const expectedHistCols = {
          'updated_at': 'INTEGER DEFAULT 0',
          'is_deleted': 'INTEGER DEFAULT 0',
          'device_id': "TEXT DEFAULT ''",
        };
        for (final entry in expectedHistCols.entries) {
          if (!existingHistCols.contains(entry.key.toLowerCase())) {
            try {
              await db.execute('ALTER TABLE hk_history ADD COLUMN "${entry.key}" ${entry.value}');
            } catch (_) {}
          }
        }
      } catch (_) {}

      // 3. hk_favorites 增量字段扩展
      try {
        final List<Map<String, dynamic>> favCols =
            await db.rawQuery('PRAGMA table_info(hk_favorites)');
        final existingFavCols =
            favCols.map((c) => c['name']?.toString().toLowerCase()).toSet();
        const expectedFavCols = {
          'updated_at': 'INTEGER DEFAULT 0',
          'is_deleted': 'INTEGER DEFAULT 0',
          'device_id': "TEXT DEFAULT ''",
        };
        for (final entry in expectedFavCols.entries) {
          if (!existingFavCols.contains(entry.key.toLowerCase())) {
            try {
              await db.execute('ALTER TABLE hk_favorites ADD COLUMN "${entry.key}" ${entry.value}');
            } catch (_) {}
          }
        }
      } catch (_) {}

      // 4. hk_storage 增量字段扩展
      try {
        final List<Map<String, dynamic>> storageCols =
            await db.rawQuery('PRAGMA table_info(hk_storage)');
        final existingStorageCols =
            storageCols.map((c) => c['name']?.toString().toLowerCase()).toSet();
        const expectedStorageCols = {
          'updated_at': 'INTEGER DEFAULT 0',
          'is_deleted': 'INTEGER DEFAULT 0',
          'device_id': "TEXT DEFAULT ''",
        };
        for (final entry in expectedStorageCols.entries) {
          if (!existingStorageCols.contains(entry.key.toLowerCase())) {
            try {
              await db.execute('ALTER TABLE hk_storage ADD COLUMN "${entry.key}" ${entry.value}');
            } catch (_) {}
          }
        }
      } catch (_) {}

      // 5. 创建多端同步墓碑表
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
        await db.execute('CREATE INDEX IF NOT EXISTS idx_tombstone_time ON hk_sync_tombstones(deleted_at)');
      } catch (_) {}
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

    // 6. 规则 SWR 零秒首帧高速缓存表
    await db.execute('''
      CREATE TABLE hk_rule_cache (
        cache_key TEXT PRIMARY KEY,
        rule_title TEXT NOT NULL,
        items_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        fingerprint TEXT
      )
    ''');

    // 7. 搜索历史记录表
    await db.execute('''
      CREATE TABLE IF NOT EXISTS hk_search_history (
        keyword TEXT PRIMARY KEY,
        search_time INTEGER
      )
    ''');

    // 8. 规则订阅源 / 资源仓库多源持久化管理表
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
  }

  // ==========================================
  // --- 1. 规则 CRUD ---
  // ==========================================
  static final Map<String, HikerRule> _titleRuleCache = {};

  static HikerRule? getCachedRuleByTitle(String title) => _titleRuleCache[title];

  /// 清空规则实体内存缓存
  static void clearMemoryRuleCache() => _titleRuleCache.clear();

  static String _cleanDuplicateHsCode(String raw) {
    final duplicateBlockPattern = RegExp(
      r'return\s+out;\s*\}\s*for\s*\(\s*var\s+i\s*=\s*0;\s*i\s*<\s*marks\.length[\s\S]*?return\s+out;\s*\}',
    );
    return raw.replaceFirstMapped(duplicateBlockPattern, (_) => 'return out;\n}');
  }

  Future<List<HikerRule>> getAllRules() async {
    return runWithDb((db) async {
      final result = await db.query('hk_rules', orderBy: 'create_time DESC');
      final list = <HikerRule>[];
      for (final json in result) {
        var r = HikerRule.fromMap(json);
        if (r.pages != null && r.pages!.contains('marks.length')) {
          final cleanedPages = _cleanDuplicateHsCode(r.pages!);
          if (cleanedPages != r.pages) {
            r = r.copyWith(pages: cleanedPages);
            unawaited(db.update(
              'hk_rules',
              {'pages': cleanedPages},
              where: 'id = ?',
              whereArgs: [r.id],
            ));
          }
        }
        _titleRuleCache[r.title] = r;
        if (r.pages != null && r.pages!.isNotEmpty && (r.title.contains('模板') || r.title.contains('聚阅') || r.group == '元模板' || r.type == 'tool')) {
          BuiltinMetaTemplateRegistry.instance.registerTemplate(r);
        }
        list.add(r);
      }
      return list;
    });
  }

  Future<HikerRule?> getRuleByTitle(String title) async {
    return runWithDb((db) async {
      final maps = await db.query(
        'hk_rules',
        where: 'title = ?',
        whereArgs: [title],
      );
      if (maps.isNotEmpty) {
        var rule = HikerRule.fromMap(maps.first);
        if (rule.pages != null && rule.pages!.contains('marks.length')) {
          final cleanedPages = _cleanDuplicateHsCode(rule.pages!);
          if (cleanedPages != rule.pages) {
            rule = rule.copyWith(pages: cleanedPages);
            unawaited(db.update(
              'hk_rules',
              {'pages': cleanedPages},
              where: 'id = ?',
              whereArgs: [rule.id],
            ));
          }
        }
        _titleRuleCache[title] = rule;
        if (rule.pages != null && rule.pages!.isNotEmpty && (rule.title.contains('模板') || rule.title.contains('聚阅') || rule.group == '元模板' || rule.type == 'tool')) {
          BuiltinMetaTemplateRegistry.instance.registerTemplate(rule);
        }
        return rule;
      }
      _titleRuleCache.remove(title);
      return null;
    });
  }

  Future<HikerRule?> getRuleById(String id) async {
    return runWithDb((db) async {
      final maps = await db.query(
        'hk_rules',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (maps.isNotEmpty) {
        return HikerRule.fromMap(maps.first);
      }
      return null;
    });
  }

  Future<int> insertOrUpdateRule(HikerRule rule) async {
    _titleRuleCache[rule.title] = rule;
    if (rule.pages != null && rule.pages!.isNotEmpty && (rule.title.contains('模板') || rule.title.contains('聚阅') || rule.group == '元模板' || rule.type == 'tool')) {
      BuiltinMetaTemplateRegistry.instance.registerTemplate(rule);
    }
    unawaited(clearRuleCache(rule.id));
    unawaited(clearRuleCache(rule.title));
    return runWithDb((db) async {
      if (_cachedRuleColumns == null || _cachedRuleColumns!.isEmpty) {
        await _ensureTableColumns(db);
      }

      final map = rule.toMap();
      map['create_time'] = DateTime.now().millisecondsSinceEpoch;

      final colNames = _cachedRuleColumns ??
          (await db.rawQuery('PRAGMA table_info(hk_rules)'))
              .map((c) => c['name']?.toString())
              .whereType<String>()
              .toSet();
      _cachedRuleColumns = colNames;

      final cleanMap = <String, dynamic>{};
      for (final col in colNames) {
        if (map.containsKey(col)) {
          cleanMap[col] = map[col];
        } else {
          final lower = col.toLowerCase();
          for (final entry in map.entries) {
            if (entry.key.toLowerCase() == lower) {
              cleanMap[col] = entry.value;
              break;
            }
          }
        }
      }

      try {
        return await db.insert(
          'hk_rules',
          cleanMap,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        final errStr = e.toString();
        final match = RegExp(r'table hk_rules has no column named (\w+)').firstMatch(errStr);
        if (match != null) {
          final missingCol = match.group(1);
          try {
            await db.execute('ALTER TABLE hk_rules ADD COLUMN "$missingCol" TEXT');
            _cachedRuleColumns?.add(missingCol!);
            cleanMap[missingCol!] = map[missingCol];
            return await db.insert(
              'hk_rules',
              cleanMap,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          } catch (_) {}
        }
        rethrow;
      }
    });
  }

  Future<int> deleteRule(String id) async {
    _titleRuleCache.removeWhere((_, r) => r.id == id || r.title == id);
    final devId = await getDeviceId();
    return runWithDb((db) async {
      String title = '';
      String actualId = id;
      try {
        final existing = await db.query(
          'hk_rules',
          columns: ['id', 'title'],
          where: 'id = ? OR title = ?',
          whereArgs: [id, id],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          actualId = existing.first['id']?.toString() ?? id;
          title = existing.first['title']?.toString() ?? '';
        }
      } catch (_) {}

      int count = await db.delete(
        'hk_rules',
        where: 'id = ?',
        whereArgs: [actualId],
      );
      if (count == 0 && title.isNotEmpty) {
        count = await db.delete(
          'hk_rules',
          where: 'title = ?',
          whereArgs: [title],
        );
      }
      if (count > 0) {
        final now = DateTime.now().millisecondsSinceEpoch;
        try {
          await db.insert(
            'hk_sync_tombstones',
            {
              'id': 'hk_rules_${actualId}_$now',
              'table_name': 'hk_rules',
              'entity_id': actualId,
              'entity_title': title,
              'deleted_at': now,
              'device_id': devId,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } catch (_) {}
        unawaited(clearRuleCache(actualId));
        if (title.isNotEmpty) unawaited(clearRuleCache(title));
        onUserDataChanged?.call();
      }
      return count;
    });
  }

  /// 批量删除小程序规则 (单条 SQL 高效批处理并记录多端同步墓碑)
  Future<int> deleteRules(Iterable<String> ids) async {
    final idList = ids.where((id) => id.trim().isNotEmpty).toList();
    if (idList.isEmpty) return 0;

    _titleRuleCache.removeWhere((_, r) => idList.contains(r.id) || idList.contains(r.title));
    final devId = await getDeviceId();
    return runWithDb((db) async {
      int count = 0;
      await db.transaction((txn) async {
        final placeholders = List.filled(idList.length, '?').join(',');
        final existing = await txn.query(
          'hk_rules',
          columns: ['id', 'title'],
          where: 'id IN ($placeholders) OR title IN ($placeholders)',
          whereArgs: [...idList, ...idList],
        );

        count = await txn.delete(
          'hk_rules',
          where: 'id IN ($placeholders) OR title IN ($placeholders)',
          whereArgs: [...idList, ...idList],
        );

        if (count > 0) {
          final now = DateTime.now().millisecondsSinceEpoch;
          for (final row in existing) {
            final entityId = row['id']?.toString() ?? '';
            final title = row['title']?.toString() ?? '';
            await txn.insert(
              'hk_sync_tombstones',
              {
                'id': 'hk_rules_${entityId}_$now',
                'table_name': 'hk_rules',
                'entity_id': entityId,
                'entity_title': title,
                'deleted_at': now,
                'device_id': devId,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      });

      if (count > 0) {
        onUserDataChanged?.call();
      }
      return count;
    });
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
  // --- 1.1 小程序分组管理体系 ---
  // ==========================================

  /// 系统内置硬性标准分组列表 (受保护，禁止删除)
  static const List<String> builtinStandardGroups = [
    '影视',
    '音乐',
    '小说',
    '漫画',
    '听书',
    '模板',
    '工具',
    '默认',
  ];

  static const String _customGroupsStorageKey = '__hiker_custom_rule_groups__';

  /// 更新规则的所属分组
  Future<int> updateRuleGroup(String ruleId, String newGroup) async {
    final cleanGroup = newGroup.trim().isEmpty ? '默认' : newGroup.trim();
    return runWithDb((db) async {
      if (_cachedRuleColumns == null || _cachedRuleColumns!.isEmpty) {
        await _ensureTableColumns(db);
      }
      final count = await db.update(
        'hk_rules',
        {'rule_group': cleanGroup},
        where: 'id = ?',
        whereArgs: [ruleId],
      );
      if (count > 0) {
        for (final entry in _titleRuleCache.entries) {
          if (entry.value.id == ruleId) {
            _titleRuleCache[entry.key] = entry.value.copyWith(group: cleanGroup);
            break;
          }
        }
      }
      return count;
    });
  }

  /// 获取用户自定义分组列表
  Future<List<String>> getCustomRuleGroups() async {
    final raw = await getVar(_customGroupsStorageKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty && !builtinStandardGroups.contains(e) && e != '全部')
            .toList();
      }
    } catch (_) {}
    return [];
  }

  /// 新建用户自定义分组
  Future<bool> addCustomRuleGroup(String groupName) async {
    final name = groupName.trim();
    if (name.isEmpty || name == '全部' || builtinStandardGroups.contains(name)) {
      return false;
    }
    final current = await getCustomRuleGroups();
    if (!current.contains(name)) {
      current.add(name);
      await putVar(_customGroupsStorageKey, jsonEncode(current));
      return true;
    }
    return false;
  }

  /// 删除用户自定义分组 (可选原子迁移关联小程序至'默认'分组，或物理批量删除规则)
  Future<bool> deleteCustomRuleGroup(String groupName, {bool deleteRules = false}) async {
    final name = groupName.trim();
    if (builtinStandardGroups.contains(name) || name == '全部') {
      return false; // 内置硬性标准分组受保护禁止删除
    }
    final db = await database;
    if (deleteRules) {
      // 物理批量彻底删除该分组下的小程序
      final rulesInGroup = await db.query('hk_rules', columns: ['id'], where: 'rule_group = ?', whereArgs: [name]);
      final ids = rulesInGroup.map((r) => r['id'].toString()).toList();
      if (ids.isNotEmpty) {
        await this.deleteRules(ids);
      }
    } else {
      // 1. 将属于该分组的小程序规则安全重置为'默认'
      await db.update(
        'hk_rules',
        {'rule_group': '默认'},
        where: 'rule_group = ?',
        whereArgs: [name],
      );
      // 2. 同步更新内存规则缓存
      for (final entry in _titleRuleCache.entries) {
        if (entry.value.group == name) {
          _titleRuleCache[entry.key] = entry.value.copyWith(group: '默认');
        }
      }
    }
    // 3. 从自定义列表中移除并持久化
    final current = await getCustomRuleGroups();
    final removed = current.remove(name);
    if (removed) {
      await putVar(_customGroupsStorageKey, jsonEncode(current));
    }
    return true;
  }

  /// 聚合获取全量可用分组：硬性标准分组 + 自定义分组 + 存量小程序自带分组
  Future<List<String>> getAllRuleGroups() async {
    final db = await database;
    final Set<String> groupSet = {...builtinStandardGroups};

    // 1. 合并自定义分组
    final customGroups = await getCustomRuleGroups();
    groupSet.addAll(customGroups);

    // 2. 合并当前数据库中所有小程序自身携带的 rule_group (保留原有分组逻辑)
    try {
      final rows = await db.rawQuery('SELECT DISTINCT rule_group FROM hk_rules');
      for (final r in rows) {
        final g = r['rule_group']?.toString().trim();
        if (g != null && g.isNotEmpty && g != '全部') {
          groupSet.add(g);
        }
      }
    } catch (_) {}

    // 3. 组织排序：内置硬性标准分组排在最前边 (影视、音乐、小说、漫画、听书、模板、工具)，其它按名称排序，'默认'兜底
    final ordered = <String>[];
    for (final std in ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具']) {
      ordered.add(std);
      groupSet.remove(std);
    }
    groupSet.remove('默认');
    groupSet.remove('全部');

    final others = groupSet.toList()..sort();
    ordered.addAll(others);
    ordered.add('默认');

    return ordered;
  }

  // ==========================================
  // --- 2. 鍙橀噺闅旂瀛樺偍 (绉诲姩绔鑼? ---
  // ==========================================

  Future<void> putVar(String key, String value) async {
    return runWithDb((db) async {
      try {
        HikerStorageBridge.updateVarMemoryCache(key, value.toString());
        await db.insert(
          'hk_storage',
          {
            'storage_key': key,
            'storage_value': value.toString(),
            'update_time': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        onUserDataChanged?.call();
      } catch (e) {
        debugPrint('[AppDatabase] putVar $key 失败: $e');
        rethrow;
      }
    });
  }

  Future<String?> getVar(String key) async {
    return runWithDb((db) async {
      final maps = await db.query(
        'hk_storage',
        where: 'storage_key = ?',
        whereArgs: [key],
      );
      if (maps.isNotEmpty) {
        return maps.first['storage_value'] as String?;
      }
      return null;
    });
  }

  /// 别名兼容：deleteVar 与 clearMyVar
  Future<void> deleteVar(String key) => clearVar(key);
  Future<void> clearMyVar(String key) => clearVar(key);

  /// 获取特定小程序规则的持久化 config 配置字典
  Future<Map<String, dynamic>> getRuleConfig(String ruleTitle) async {
    final title = ruleTitle.trim();
    if (title.isEmpty) return {};
    try {
      final key = '__rule_config__:$title';
      final str = await getVar(key);
      if (str != null && str.trim().isNotEmpty) {
        final decoded = jsonDecode(str);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (e) {
      debugPrint('[AppDatabase] getRuleConfig 失败: $e');
    }
    return {};
  }

  /// 保存特定小程序规则的持久化 config 配置字典
  Future<void> saveRuleConfig(String ruleTitle, Map<String, dynamic> config) async {
    final title = ruleTitle.trim();
    if (title.isEmpty) return;
    try {
      final key = '__rule_config__:$title';
      await putVar(key, jsonEncode(config));
    } catch (e) {
      debugPrint('[AppDatabase] saveRuleConfig 失败: $e');
    }
  }

  /// 鑾峰彇鎸囧畾鍓嶇紑鐨勬墍鏈夊彉閲?(鐢ㄤ簬 JS 娌欑蹇€熼鐑紦瀛?
  Future<Map<String, String>> getVarsByPrefix(String prefix) async {
    return runWithDb((db) async {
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
    });
  }

  /// 听书章节断点记忆：保存特定书籍特定章节的播放进度 (毫秒)
  Future<void> saveAudiobookProgress(String bookId, int chapterIndex, int positionMs) async {
    try {
      final key = 'audiobook_pos_${bookId}_$chapterIndex';
      final metaKey = 'audiobook_last_$bookId';
      await putVar(key, positionMs.toString());
      await putVar(metaKey, jsonEncode({
        'chapterIndex': chapterIndex,
        'positionMs': positionMs,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      }));
    } catch (e) {
      debugPrint('[AppDatabase] 保存听书断点进度失败 (安全静默降级): $e');
    }
  }

  /// 听书章节断点记忆：读取特定书籍特定章节的播放进度 (毫秒)
  Future<int> getAudiobookProgress(String bookId, int chapterIndex) async {
    try {
      final key = 'audiobook_pos_${bookId}_$chapterIndex';
      final val = await getVar(key);
      if (val != null) {
        return int.tryParse(val) ?? 0;
      }
    } catch (e) {
      debugPrint('[AppDatabase] 读取听书断点进度失败: $e');
    }
    return 0;
  }

  /// 获取指定有声书最后一次收听的章节与进度
  Future<Map<String, dynamic>?> getLastPlayedAudiobookChapter(String bookId) async {
    try {
      final metaKey = 'audiobook_last_$bookId';
      final val = await getVar(metaKey);
      if (val != null) {
        return jsonDecode(val) as Map<String, dynamic>?;
      }
    } catch (e) {
      debugPrint('[AppDatabase] 读取听书最后收听记录失败: $e');
    }
    return null;
  }

  /// 获取所有存储变量 (用于沙箱隔离命名空间多维度预热与跨作用域自愈)
  Future<Map<String, String>> getAllVars() async {
    return runWithDb((db) async {
      final maps = await db.query('hk_storage');
      final result = <String, String>{};
      for (final map in maps) {
        final k = map['storage_key'] as String?;
        final v = map['storage_value'] as String?;
        if (k != null && v != null) {
          result[k] = v;
        }
      }
      return result;
    });
  }

  Future<void> clearVar(String key) async {
    return runWithDb((db) async {
      HikerStorageBridge.updateVarMemoryCache(key, '');
      await db.delete(
        'hk_storage',
        where: 'storage_key = ?',
        whereArgs: [key],
      );
    });
  }

  /// 批量清理指定前缀的存储变量（用于短效凭据失效后的沙箱缓存自动清理与自愈）
  Future<void> clearVarsByPrefix(String prefix) async {
    return runWithDb((db) async {
      await db.delete(
        'hk_storage',
        where: 'storage_key LIKE ?',
        whereArgs: ['$prefix%'],
      );
    });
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
    bool allowResetProgress = false,
  }) async {
    return runWithDb((db) async {
      int effectiveProgress = progress;
      int effectiveDuration = duration;

      // 1. 智能完播判定：若播放达到 92% 或最后 15 秒内，判定为本集已完播，断点重置为 0 从头播放
      if (effectiveDuration > 30) {
        final ratio = effectiveProgress / effectiveDuration;
        if (ratio >= 0.92 || (effectiveDuration - effectiveProgress) <= 15) {
          effectiveProgress = 0;
        }
      }

      if (detailUrl.isNotEmpty) {
        // 2. 单集独立进度持久化（保证多集之间各自断点互不覆盖、永不串集）
        if (episodeTitle.isNotEmpty) {
          final cleanEp = _cleanTitleText(episodeTitle);
          final epKey = 'play_pos:$detailUrl#$cleanEp';
          if (effectiveProgress > 3 || allowResetProgress || effectiveProgress == 0) {
            await putVar(epKey, '$effectiveProgress|$effectiveDuration|${DateTime.now().millisecondsSinceEpoch}');
          }
        }

        if (!allowResetProgress) {
          final existing = await db.query(
            'hk_history',
            columns: ['progress', 'duration', 'episode_title'],
            where: 'rule_title = ? AND detail_url = ?',
            whereArgs: [ruleTitle, detailUrl],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            final oldProgress = existing.first['progress'] as int? ?? 0;
            final oldDuration = existing.first['duration'] as int? ?? 0;
            final oldEp = existing.first['episode_title']?.toString() ?? '';
            final sameEpisode = _isSameEpisode(oldEp, episodeTitle);
            if (sameEpisode) {
              // 仅在刚起播 0~3 秒（播放未就绪/刚进入）时保护原断点不被 0 冲刷；
              // 播放超过 3 秒后，无论是继续播放还是拖动快退重温，均精准信任最新进度！
              if (progress <= 3 && oldProgress > 3) {
                effectiveProgress = oldProgress;
              }
              if (effectiveDuration <= 0 && oldDuration > 0) {
                effectiveDuration = oldDuration;
              }
            }
          }
        }
        await db.delete(
          'hk_history',
          where: 'rule_title = ? AND detail_url = ?',
          whereArgs: [ruleTitle, detailUrl],
        );
      }
      await db.insert(
        'hk_history',
        {
          'rule_title': ruleTitle,
          'series_title': seriesTitle,
          'episode_title': episodeTitle,
          'detail_url': detailUrl,
          'video_url': videoUrl,
          'pic_url': picUrl,
          'progress': effectiveProgress,
          'duration': effectiveDuration,
          'update_time': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      onUserDataChanged?.call();
    });
  }

  /// 获取整部剧的最后观看历史足迹 (包含集数、进度、总时长)
  Future<Map<String, dynamic>?> getDetailHistory(String ruleTitle, String detailUrl) async {
    return runWithDb((db) async {
      if (detailUrl.isEmpty) return null;
      final res = await db.query(
        'hk_history',
        where: 'detail_url = ? OR detail_url LIKE ?',
        whereArgs: [detailUrl, '${detailUrl.split("@rule=")[0]}%'],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      return res.isNotEmpty ? res.first : null;
    });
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
    return runWithDb((db) async {
      return await db.query(
        'hk_history',
        orderBy: 'update_time DESC',
        limit: limit,
      );
    });
  }

  Future<void> clearAllHistory() async {
    return runWithDb((db) async {
      await db.delete('hk_history');
      onUserDataChanged?.call();
    });
  }

  /// 清除指定小程序的全部历史足迹
  Future<void> deleteHistoryByRule(String ruleTitle) async {
    return runWithDb((db) async {
      await db.delete('hk_history', where: 'rule_title = ?', whereArgs: [ruleTitle]);
      onUserDataChanged?.call();
    });
  }

  /// 一键清理全部 0 秒 / 0% 未起播的无效僵尸历史
  Future<int> clearZeroProgressHistory() async {
    return runWithDb((db) async {
      final count = await db.delete('hk_history', where: 'progress <= 0 AND duration <= 0');
      onUserDataChanged?.call();
      return count;
    });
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
    return runWithDb((db) async {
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
      onUserDataChanged?.call();
    });
  }

  Future<bool> isFavorite(String id) async {
    return runWithDb((db) async {
      final maps = await db.query(
        'hk_favorites',
        where: 'id = ?',
        whereArgs: [id],
      );
      return maps.isNotEmpty;
    });
  }

  Future<void> removeFavorite(String id) async {
    final devId = await getDeviceId();
    return runWithDb((db) async {
      await db.delete(
        'hk_favorites',
        where: 'id = ?',
        whereArgs: [id],
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      try {
        await db.insert(
          'hk_sync_tombstones',
          {
            'id': 'hk_favorites_${id}_$now',
            'table_name': 'hk_favorites',
            'entity_id': id,
            'entity_title': '',
            'deleted_at': now,
            'device_id': devId,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (_) {}
      onUserDataChanged?.call();
    });
  }

  Future<List<Map<String, dynamic>>> getAllFavorites() async {
    return runWithDb((db) async {
      return await db.query('hk_favorites', orderBy: 'create_time DESC');
    });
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
  // --- 5.1 多端增量变更集 (Delta ChangeSet) ---
  // ==========================================

  static String? _cachedDeviceId;

  /// 获取或生成本地唯一稳定设备指纹 ID
  Future<String> getDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }
    final cached = await getVar('sys_device_id');
    if (cached != null && cached.isNotEmpty) {
      _cachedDeviceId = cached;
      return cached;
    }
    final newId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${(1000 + (DateTime.now().microsecond % 9000))}';
    await putVar('sys_device_id', newId);
    _cachedDeviceId = newId;
    return newId;
  }

  /// 记录实体删除墓碑
  Future<void> recordTombstone(
    String tableName,
    String entityId, {
    String entityTitle = '',
    DatabaseExecutor? executor,
    String? deviceId,
  }) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final devId = deviceId ?? await getDeviceId();
      final exec = executor ?? (await database);
      await exec.insert(
        'hk_sync_tombstones',
        {
          'id': '${tableName}_${entityId}_$now',
          'table_name': tableName,
          'entity_id': entityId,
          'entity_title': entityTitle,
          'deleted_at': now,
          'device_id': devId,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  /// 导出自 sinceTimestamp 以来的增量变更集
  Future<DeltaChangeSet> exportDelta({required int sinceTimestamp}) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final devId = await getDeviceId();

    // 1. 规则增量
    final rawRules = await db.query(
      'hk_rules',
      where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );
    final ruleDeletesRaw = await db.query(
      'hk_sync_tombstones',
      where: 'table_name = ? AND deleted_at > ?',
      whereArgs: ['hk_rules', sinceTimestamp],
    );
    final ruleDeletes = ruleDeletesRaw
        .map((r) => {
              'id': r['entity_id'],
              'title': r['entity_title'],
              'deleted_at': r['deleted_at'],
            })
        .toList();

    // 2. 历史增量
    final rawHistory = await db.query(
      'hk_history',
      where: '(updated_at > ? OR (updated_at = 0 AND update_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
      orderBy: 'update_time DESC',
      limit: 100,
    );
    final historyDeletesRaw = await db.query(
      'hk_sync_tombstones',
      where: 'table_name = ? AND deleted_at > ?',
      whereArgs: ['hk_history', sinceTimestamp],
    );
    final historyDeletes = historyDeletesRaw
        .map((r) => {
              'id': r['entity_id'],
              'deleted_at': r['deleted_at'],
            })
        .toList();

    // 3. 收藏增量
    final rawFavorites = await db.query(
      'hk_favorites',
      where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );
    final favDeletesRaw = await db.query(
      'hk_sync_tombstones',
      where: 'table_name = ? AND deleted_at > ?',
      whereArgs: ['hk_favorites', sinceTimestamp],
    );
    final favDeletes = favDeletesRaw
        .map((r) => {
              'id': r['entity_id'],
              'deleted_at': r['deleted_at'],
            })
        .toList();

    // 4. 沙箱存储增量
    final rawStorage = await db.query(
      'hk_storage',
      where: 'updated_at > ? OR (updated_at = 0 AND update_time > ?)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );

    return DeltaChangeSet(
      schemaVersion: 2,
      deviceId: devId,
      clientType: 'mobile',
      sinceTimestamp: sinceTimestamp,
      timestamp: now,
      rules: DeltaEntityGroup(upserts: rawRules, deletes: ruleDeletes),
      history: DeltaEntityGroup(upserts: rawHistory, deletes: historyDeletes),
      favorites: DeltaEntityGroup(upserts: rawFavorites, deletes: favDeletes),
      storage: DeltaEntityGroup(upserts: rawStorage, deletes: const []),
    );
  }

  /// 应用外部增量变更包 (LWW 时间戳仲裁 + 墓碑物理删除 + 播放进度防倒退)
  Future<int> applyDelta(DeltaChangeSet delta) async {
    final myDeviceId = await getDeviceId();
    // 忽略来自本设备的环路增量包
    if (delta.deviceId.isNotEmpty && delta.deviceId == myDeviceId) {
      return 0;
    }

    final db = await database;
    int mergedCount = 0;

    await db.transaction((txn) async {
      final now = DateTime.now().millisecondsSinceEpoch;

      // --- 1. 处理墓碑删除 (Deletes) ---
      // 1.1 规则墓碑
      for (final del in delta.rules.deletes) {
        final entityId = del['id']?.toString();
        if (entityId != null && entityId.isNotEmpty) {
          final count = await txn.delete(
            'hk_rules',
            where: 'id = ?',
            whereArgs: [entityId],
          );
          if (count > 0) mergedCount += count;
          await txn.insert(
            'hk_sync_tombstones',
            {
              'id': 'hk_rules_${entityId}_$now',
              'table_name': 'hk_rules',
              'entity_id': entityId,
              'entity_title': del['title']?.toString() ?? '',
              'deleted_at': (del['deleted_at'] as num?)?.toInt() ?? now,
              'device_id': delta.deviceId,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // 1.2 收藏墓碑
      for (final del in delta.favorites.deletes) {
        final entityId = del['id']?.toString();
        if (entityId != null && entityId.isNotEmpty) {
          final count = await txn.delete(
            'hk_favorites',
            where: 'id = ?',
            whereArgs: [entityId],
          );
          if (count > 0) mergedCount += count;
          await txn.insert(
            'hk_sync_tombstones',
            {
              'id': 'hk_favorites_${entityId}_$now',
              'table_name': 'hk_favorites',
              'entity_id': entityId,
              'entity_title': '',
              'deleted_at': (del['deleted_at'] as num?)?.toInt() ?? now,
              'device_id': delta.deviceId,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // 1.3 历史墓碑
      for (final del in delta.history.deletes) {
        final entityId = del['id']?.toString();
        if (entityId != null && entityId.isNotEmpty) {
          final count = await txn.delete(
            'hk_history',
            where: 'id = ?',
            whereArgs: [entityId],
          );
          if (count > 0) mergedCount += count;
        }
      }

      // --- 2. 处理增量新增/更新 (Upserts) ---
      // 2.1 规则合流 (以 updated_at 细粒度比较，新覆盖旧；同时若已被墓碑删除则跳过)
      for (final r in delta.rules.upserts) {
        final ruleId = r['id']?.toString();
        if (ruleId == null || ruleId.isEmpty) continue;

        final tombstones = await txn.query(
          'hk_sync_tombstones',
          where: 'table_name = ? AND entity_id = ?',
          whereArgs: ['hk_rules', ruleId],
          limit: 1,
        );
        final remoteUpdated = (r['updated_at'] as num?)?.toInt() ?? (r['create_time'] as num?)?.toInt() ?? 0;
        if (tombstones.isNotEmpty) {
          final tombDeletedAt = (tombstones.first['deleted_at'] as num?)?.toInt() ?? 0;
          if (tombDeletedAt >= remoteUpdated) {
            continue;
          }
        }

        final local = await txn.query(
          'hk_rules',
          columns: ['id', 'updated_at', 'create_time'],
          where: 'id = ?',
          whereArgs: [ruleId],
          limit: 1,
        );
        if (local.isNotEmpty) {
          final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['create_time'] as num?)?.toInt() ?? 0;
          if (localUpdated >= remoteUpdated && remoteUpdated > 0) {
            continue;
          }
        }

        await txn.insert(
          'hk_rules',
          Map<String, dynamic>.from(r),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        mergedCount++;
      }

      // 2.2 收藏合流 (检查墓碑，无墓碑则写入)
      for (final f in delta.favorites.upserts) {
        final favId = f['id']?.toString();
        if (favId == null || favId.isEmpty) continue;
        final tombstones = await txn.query(
          'hk_sync_tombstones',
          where: 'table_name = ? AND entity_id = ?',
          whereArgs: ['hk_favorites', favId],
          limit: 1,
        );
        final remoteUpdated = (f['updated_at'] as num?)?.toInt() ?? (f['create_time'] as num?)?.toInt() ?? 0;
        if (tombstones.isNotEmpty) {
          final tombDeletedAt = (tombstones.first['deleted_at'] as num?)?.toInt() ?? 0;
          if (tombDeletedAt >= remoteUpdated) {
            continue;
          }
        }

        await txn.insert(
          'hk_favorites',
          Map<String, dynamic>.from(f),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        mergedCount++;
      }

      // 2.3 历史记录合流 (播放进度防倒退保护)
      for (final h in delta.history.upserts) {
        final ruleTitle = h['rule_title']?.toString() ?? '';
        final detailUrl = h['detail_url']?.toString() ?? '';
        if (ruleTitle.isEmpty || detailUrl.isEmpty) continue;

        final remoteProgress = (h['progress'] as num?)?.toInt() ?? 0;
        final remoteUpdated = (h['updated_at'] as num?)?.toInt() ?? (h['update_time'] as num?)?.toInt() ?? 0;

        final existing = await txn.query(
          'hk_history',
          where: 'rule_title = ? AND detail_url = ?',
          whereArgs: [ruleTitle, detailUrl],
          limit: 1,
        );

        if (existing.isNotEmpty) {
          final localProgress = (existing.first['progress'] as num?)?.toInt() ?? 0;
          final localUpdated = (existing.first['updated_at'] as num?)?.toInt() ?? (existing.first['update_time'] as num?)?.toInt() ?? 0;

          if (localProgress > remoteProgress && (remoteUpdated - localUpdated).abs() < 12 * 3600 * 1000) {
            final merged = Map<String, dynamic>.from(h);
            merged['progress'] = localProgress;
            await txn.delete('hk_history', where: 'rule_title = ? AND detail_url = ?', whereArgs: [ruleTitle, detailUrl]);
            await txn.insert('hk_history', merged, conflictAlgorithm: ConflictAlgorithm.replace);
            mergedCount++;
            continue;
          }
        }

        await txn.delete('hk_history', where: 'rule_title = ? AND detail_url = ?', whereArgs: [ruleTitle, detailUrl]);
        await txn.insert('hk_history', Map<String, dynamic>.from(h), conflictAlgorithm: ConflictAlgorithm.replace);
        mergedCount++;
      }

      // 2.4 沙箱存储合流
      for (final s in delta.storage.upserts) {
        final key = s['storage_key']?.toString();
        if (key == null || key.isEmpty) continue;
        await txn.insert('hk_storage', Map<String, dynamic>.from(s), conflictAlgorithm: ConflictAlgorithm.replace);
        mergedCount++;
      }
    });

    return mergedCount;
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

  /// 保存规则执行结果快照 (用于 SWR 零秒首帧直出，并持久化规则指纹用于变动失效检测)
  Future<void> saveRuleCache(
    String cacheKey,
    String ruleTitle,
    String itemsJson, {
    String? fingerprint,
  }) async {
    return runWithDb((db) async {
      final values = <String, dynamic>{
        'cache_key': cacheKey,
        'rule_title': ruleTitle,
        'items_json': itemsJson,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'fingerprint': fingerprint ?? '',
      };
      try {
        await db.insert(
          'hk_rule_cache',
          values,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        if (_isMisuseException(e)) rethrow;
        debugPrint('[AppDatabase] saveRuleCache 自愈重试: $e');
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
            await db.execute('ALTER TABLE hk_rule_cache ADD COLUMN fingerprint TEXT;');
          } catch (_) {}
          await db.insert(
            'hk_rule_cache',
            values,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } catch (_) {}
      }
    });
  }

  /// 获取规则执行结果快照 (内置指纹变动比对与 TTL 4小时自动失效)
  Future<Map<String, dynamic>?> getRuleCache(
    String cacheKey, {
    String? expectedFingerprint,
    Duration maxAge = const Duration(hours: 4),
  }) async {
    return runWithDb((db) async {
      final res = await db.query(
        'hk_rule_cache',
        where: 'cache_key = ?',
        whereArgs: [cacheKey],
        limit: 1,
      );
      if (res.isEmpty) return null;
      final record = res.first;
      final updatedAt = record['updated_at'] as int? ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - updatedAt;

      // 1. TTL 过期检测 (默认超过 4 小时判定失效)
      if (age > maxAge.inMilliseconds) {
        debugPrint('[AppDatabase] 规则快照已超过保质期 ($age ms)，自动失效');
        unawaited(clearRuleCache(cacheKey));
        return null;
      }

      // 2. 指纹变动检测 (规则源码/版本发生变化，旧缓存立即物理作废)
      if (expectedFingerprint != null && expectedFingerprint.isNotEmpty) {
        final cachedFp = record['fingerprint']?.toString();
        if (cachedFp != null && cachedFp.isNotEmpty && cachedFp != expectedFingerprint) {
          debugPrint('[AppDatabase] 规则指纹已变更 ($cachedFp -> $expectedFingerprint)，旧缓存立即失效');
          unawaited(clearRuleCache(cacheKey));
          return null;
        }
      }

      return record;
    });
  }

  /// 清除指定规则或键名的快照缓存 (支持 cacheKey、ruleTitle 或 ruleId 前缀全量模糊抹除)
  Future<void> clearRuleCache(String keyOrTitleOrRuleId) async {
    return runWithDb((db) async {
      await db.delete(
        'hk_rule_cache',
        where: 'cache_key = ? OR rule_title = ? OR cache_key LIKE ?',
        whereArgs: [keyOrTitleOrRuleId, keyOrTitleOrRuleId, '$keyOrTitleOrRuleId%'],
      );
    });
  }

  /// 获取所有离线规则快照条目总数
  Future<int> getRuleCacheCount() async {
    return runWithDb((db) async {
      try {
        final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM hk_rule_cache');
        if (res.isNotEmpty && res.first['cnt'] != null) {
          return (res.first['cnt'] as num).toInt();
        }
      } catch (_) {}
      return 0;
    });
  }

  /// 清除全部离线规则快照缓存 (供设置页手动清除缓存使用)
  Future<void> clearAllRuleCaches() async {
    return runWithDb((db) async {
      try {
        await db.delete('hk_rule_cache');
      } catch (_) {}
    });
  }

  // ==========================================
  // --- 7. 搜索历史足迹持久化 ---
  // ==========================================

  Future<void> addSearchHistory(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    return runWithDb((db) async {
      await db.insert(
        'hk_search_history',
        {
          'keyword': clean,
          'search_time': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<List<String>> getSearchHistory({int limit = 25}) async {
    return runWithDb((db) async {
      final res = await db.query(
        'hk_search_history',
        orderBy: 'search_time DESC',
        limit: limit,
      );
      return res.map((e) => e['keyword'] as String).toList();
    });
  }

  Future<void> clearSearchHistory() async {
    return runWithDb((db) async {
      await db.delete('hk_search_history');
    });
  }

  Future<void> removeSearchHistory(String keyword) async {
    return runWithDb((db) async {
      await db.delete(
        'hk_search_history',
        where: 'keyword = ?',
        whereArgs: [keyword],
      );
    });
  }

  // ==========================================
  // --- 8. 视频断点续播查询 ---
  // ==========================================

  Future<int?> getPlaybackProgress(
    String videoUrl, {
    String? detailUrl,
    String? episodeTitle,
  }) async {
    return runWithDb((db) async {
      // 🚀 0. 优先从单集独立断点缓存中精准获取（各集独立互不干扰）
      if (detailUrl != null && detailUrl.isNotEmpty && episodeTitle != null && episodeTitle.isNotEmpty) {
        final cleanEp = _cleanTitleText(episodeTitle);
        final epKey = 'play_pos:$detailUrl#$cleanEp';
        final cached = await getVar(epKey);
        if (cached != null && cached.isNotEmpty) {
          final parts = cached.split('|');
          final pos = int.tryParse(parts[0]);
          if (pos != null) {
            // 如果完播归零，返回 0 或 null
            if (pos == 0) return 0;
            if (pos > 3) return pos;
          }
        }
      }

      if (videoUrl.isNotEmpty) {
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
      }

      // 兜底：动态鉴权播放链接每次刷新都会变化，通过 detail_url + 集数标题回溯断点进度
      if (detailUrl != null && detailUrl.isNotEmpty) {
        final hasEp = episodeTitle != null && episodeTitle.isNotEmpty;
        final res = await db.query(
          'hk_history',
          columns: ['progress', 'duration', 'episode_title'],
          where: hasEp ? 'detail_url = ? AND episode_title = ?' : 'detail_url = ?',
          whereArgs: hasEp ? [detailUrl, episodeTitle] : [detailUrl],
          orderBy: 'update_time DESC',
          limit: 1,
        );
        if (res.isNotEmpty) {
          final p = res.first['progress'] as int?;
          if (p != null && p > 3) return p;
        }

        // 若带 episodeTitle 精确匹配未命中（可能存在 HTML 颜色标签、全角双引号或空白差异），进行清洗兜底比对
        if (hasEp) {
          final allEpisodes = await db.query(
            'hk_history',
            columns: ['progress', 'duration', 'episode_title'],
            where: 'detail_url = ?',
            whereArgs: [detailUrl],
            orderBy: 'update_time DESC',
          );
          for (final row in allEpisodes) {
            final rowEp = row['episode_title']?.toString() ?? '';
            if (_isSameEpisode(rowEp, episodeTitle)) {
              final p = row['progress'] as int?;
              if (p != null && p > 3) return p;
            }
          }
        }

        // 容错匹配：如果 detailUrl 包含 @rule= 或数据库历史中保存了带 @rule= 的变体链接
        final pureDetailUrl = detailUrl.split('@rule=')[0].trim();
        final queryPattern = '$pureDetailUrl@rule=%';
        final variants = await db.query(
          'hk_history',
          columns: ['progress', 'duration', 'episode_title'],
          where: 'detail_url = ? OR detail_url LIKE ?',
          whereArgs: [pureDetailUrl, queryPattern],
          orderBy: 'update_time DESC',
        );
        if (variants.isNotEmpty) {
          if (hasEp) {
            for (final row in variants) {
              final rowEp = row['episode_title']?.toString() ?? '';
              if (_isSameEpisode(rowEp, episodeTitle)) {
                final p = row['progress'] as int?;
                if (p != null && p > 3) return p;
              }
            }
            return null;
          }
          final p = variants.first['progress'] as int?;
          if (p != null && p > 3) return p;
        }
      }
      return null;
    });
  }

  static bool _isSameEpisode(String a, String b) {
    final cleanA = _cleanTitleText(a).trim();
    final cleanB = _cleanTitleText(b).trim();
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    if (cleanA == cleanB) return true;

    // 提取标题中的纯集数数字并严格核对
    final numRegex = RegExp(r'\d+');
    final matchA = numRegex.firstMatch(cleanA);
    final matchB = numRegex.firstMatch(cleanB);
    if (matchA != null && matchB != null) {
      final numA = int.tryParse(matchA.group(0)!);
      final numB = int.tryParse(matchB.group(0)!);
      if (numA != null && numB != null) {
        return numA == numB;
      }
    }

    // 无数字时若其中一个完全包含另一个且长度差在 2 字符内 (如带有前后缀括号)
    if (cleanA.contains(cleanB) || cleanB.contains(cleanA)) {
      if ((cleanA.length - cleanB.length).abs() <= 2) {
        return true;
      }
    }

    return false;
  }

  static String _cleanTitleText(String text) {
    return text
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('“', '')
        .replaceAll('”', '')
        .replaceAll('"', '')
        .trim();
  }

  // ==========================================
  // 规则订阅源 / 资源仓库多源持久化管理 (hk_rule_sources)
  // 纯白盒中立，无任何硬编码默认源
  // ==========================================

  Future<List<RuleSource>> getRuleSources() async {
    return runWithDb((db) async {
      try {
        final List<Map<String, dynamic>> maps = await db.query(
          'hk_rule_sources',
          orderBy: 'is_active DESC, created_at DESC',
        );
        return maps.map((m) => RuleSource.fromMap(m)).toList();
      } catch (e) {
        if (_isMisuseException(e)) rethrow;
        debugPrint('[AppDatabase] getRuleSources query error (auto-healing): $e');
        try {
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
          final List<Map<String, dynamic>> maps = await db.query(
            'hk_rule_sources',
            orderBy: 'is_active DESC, created_at DESC',
          );
          return maps.map((m) => RuleSource.fromMap(m)).toList();
        } catch (_) {
          return [];
        }
      }
    });
  }

  Future<RuleSource?> getActiveRuleSource() async {
    return runWithDb((db) async {
      try {
        final List<Map<String, dynamic>> maps = await db.query(
          'hk_rule_sources',
          where: 'is_active = 1',
          limit: 1,
        );
        if (maps.isNotEmpty) {
          return RuleSource.fromMap(maps.first);
        }
        return null;
      } catch (e) {
        if (_isMisuseException(e)) rethrow;
        debugPrint('[AppDatabase] getActiveRuleSource query error: $e');
        return null;
      }
    });
  }

  Future<void> addRuleSource(RuleSource source) async {
    return runWithDb((db) async {
      await db.transaction((txn) async {
        if (source.isActive) {
          await txn.update('hk_rule_sources', {'is_active': 0});
        }
        await txn.insert(
          'hk_rule_sources',
          source.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });
    });
  }

  Future<void> updateRuleSource(RuleSource source) async {
    return runWithDb((db) async {
      await db.transaction((txn) async {
        if (source.isActive) {
          await txn.update(
            'hk_rule_sources',
            {'is_active': 0},
            where: 'id != ?',
            whereArgs: [source.id],
          );
        }
        await txn.update(
          'hk_rule_sources',
          source.toMap(),
          where: 'id = ?',
          whereArgs: [source.id],
        );
      });
    });
  }

  Future<void> deleteRuleSource(String id) async {
    return runWithDb((db) async {
      await db.delete('hk_rule_sources', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> setActiveRuleSource(String id) async {
    return runWithDb((db) async {
      await db.transaction((txn) async {
        await txn.update('hk_rule_sources', {'is_active': 0});
        await txn.update(
          'hk_rule_sources',
          {'is_active': 1},
          where: 'id = ?',
          whereArgs: [id],
        );
      });
    });
  }

  Future<void> clearAllRuleSources() async {
    return runWithDb((db) async {
      await db.delete('hk_rule_sources');
    });
  }
}
