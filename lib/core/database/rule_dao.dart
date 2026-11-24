import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_source.dart';

/// 视界小程序规则与订阅源数据访问对象 (RuleDao)
/// 负责规则增删改查、内存缓存、分组管理、订阅源管理与 SWR 快照
class RuleDao {
  final Future<Database> Function() _getDb;
  final Future<void> Function(Database db) _ensureTableColumns;
  final Future<void> Function(String key, String value) _putVar;
  final Future<String?> Function(String key) _getVar;

  RuleDao(
    this._getDb, {
    required Future<void> Function(Database db) ensureTableColumns,
    required Future<void> Function(String key, String value) putVar,
    required Future<String?> Function(String key) getVar,
  })  : _ensureTableColumns = ensureTableColumns,
        _putVar = putVar,
        _getVar = getVar;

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

  // ==========================================
  // --- 1. 规则 CRUD ---
  // ==========================================

  Future<List<HikerRule>> getAllRules() async {
    final db = await _getDb();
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
      list.add(r);
    }
    return list;
  }

  Future<HikerRule?> getRuleByTitle(String title) async {
    final db = await _getDb();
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
      return rule;
    }
    _titleRuleCache.remove(title);
    return null;
  }

  Future<int> insertOrUpdateRule(HikerRule rule) async {
    _titleRuleCache[rule.title] = rule;
    final db = await _getDb();
    await _ensureTableColumns(db);

    final map = rule.toMap();
    map['create_time'] = DateTime.now().millisecondsSinceEpoch;

    final columns = await db.rawQuery('PRAGMA table_info(hk_rules)');
    final colNames =
        columns.map((c) => c['name']?.toString()).whereType<String>().toSet();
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
      final match = RegExp(r'table hk_rules has no column named (\w+)')
          .firstMatch(errStr);
      if (match != null) {
        final missingCol = match.group(1);
        try {
          await db.execute('ALTER TABLE hk_rules ADD COLUMN "$missingCol" TEXT');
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
  }

  Future<int> deleteRule(String id) async {
    _titleRuleCache.removeWhere((_, r) => r.id == id);
    final db = await _getDb();
    return await db.delete(
      'hk_rules',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setActiveRuleId(String ruleId) async {
    await _putVar('__system_active_rule_id__', ruleId);
  }

  Future<String?> getActiveRuleId() async {
    return await _getVar('__system_active_rule_id__');
  }

  // ==========================================
  // --- 2. 小程序分组管理体系 ---
  // ==========================================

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

  Future<int> updateRuleGroup(String ruleId, String newGroup) async {
    final cleanGroup = newGroup.trim().isEmpty ? '默认' : newGroup.trim();
    final db = await _getDb();
    await _ensureTableColumns(db);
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
  }

  Future<List<String>> getCustomRuleGroups() async {
    final raw = await _getVar(_customGroupsStorageKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) =>
                e.isNotEmpty && !builtinStandardGroups.contains(e) && e != '全部')
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<bool> addCustomRuleGroup(String groupName) async {
    final name = groupName.trim();
    if (name.isEmpty || name == '全部' || builtinStandardGroups.contains(name)) {
      return false;
    }
    final current = await getCustomRuleGroups();
    if (!current.contains(name)) {
      current.add(name);
      await _putVar(_customGroupsStorageKey, jsonEncode(current));
      return true;
    }
    return false;
  }

  Future<bool> deleteCustomRuleGroup(String groupName) async {
    final name = groupName.trim();
    if (builtinStandardGroups.contains(name) || name == '全部') {
      return false;
    }
    final db = await _getDb();
    await db.update(
      'hk_rules',
      {'rule_group': '默认'},
      where: 'rule_group = ?',
      whereArgs: [name],
    );
    for (final entry in _titleRuleCache.entries) {
      if (entry.value.group == name) {
        _titleRuleCache[entry.key] = entry.value.copyWith(group: '默认');
      }
    }
    final current = await getCustomRuleGroups();
    final removed = current.remove(name);
    if (removed) {
      await _putVar(_customGroupsStorageKey, jsonEncode(current));
    }
    return true;
  }

  Future<List<String>> getAllRuleGroups() async {
    final db = await _getDb();
    final Set<String> groupSet = {...builtinStandardGroups};

    final customGroups = await getCustomRuleGroups();
    groupSet.addAll(customGroups);

    try {
      final rows =
          await db.rawQuery('SELECT DISTINCT rule_group FROM hk_rules');
      for (final r in rows) {
        final g = r['rule_group']?.toString().trim();
        if (g != null && g.isNotEmpty && g != '全部') {
          groupSet.add(g);
        }
      }
    } catch (_) {}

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
  // --- 3. 规则 SWR 零秒首帧高速缓存 ---
  // ==========================================

  Future<void> saveRuleCache(
    String cacheKey,
    String ruleTitle,
    String itemsJson, {
    String? fingerprint,
  }) async {
    final values = <String, dynamic>{
      'cache_key': cacheKey,
      'rule_title': ruleTitle,
      'items_json': itemsJson,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'fingerprint': fingerprint ?? '',
    };
    try {
      final db = await _getDb();
      await db.insert(
        'hk_rule_cache',
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {
      try {
        final db = await _getDb();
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
  }

  Future<Map<String, dynamic>?> getRuleCache(
    String cacheKey, {
    String? expectedFingerprint,
    Duration maxAge = const Duration(hours: 4),
  }) async {
    final db = await _getDb();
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

    if (age > maxAge.inMilliseconds) {
      unawaited(clearRuleCache(cacheKey));
      return null;
    }

    if (expectedFingerprint != null && expectedFingerprint.isNotEmpty) {
      final cachedFp = record['fingerprint']?.toString();
      if (cachedFp != null && cachedFp.isNotEmpty && cachedFp != expectedFingerprint) {
        unawaited(clearRuleCache(cacheKey));
        return null;
      }
    }

    return record;
  }

  Future<void> clearRuleCache(String keyOrTitleOrRuleId) async {
    final db = await _getDb();
    await db.delete(
      'hk_rule_cache',
      where: 'cache_key = ? OR rule_title = ? OR cache_key LIKE ?',
      whereArgs: [keyOrTitleOrRuleId, keyOrTitleOrRuleId, '$keyOrTitleOrRuleId%'],
    );
  }

  // ==========================================
  // --- 4. 规则订阅源 / 仓库多源持久化管理 ---
  // ==========================================

  Future<List<RuleSource>> getRuleSources() async {
    try {
      final db = await _getDb();
      final List<Map<String, dynamic>> maps = await db.query(
        'hk_rule_sources',
        orderBy: 'is_active DESC, created_at DESC',
      );
      return maps.map((m) => RuleSource.fromMap(m)).toList();
    } catch (e) {
      debugPrint('[RuleDao] getRuleSources query error (auto-healing): $e');
      try {
        final db = await _getDb();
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
  }

  Future<RuleSource?> getActiveRuleSource() async {
    try {
      final db = await _getDb();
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
      debugPrint('[RuleDao] getActiveRuleSource query error: $e');
      return null;
    }
  }

  Future<void> addRuleSource(RuleSource source) async {
    final db = await _getDb();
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
  }

  Future<void> updateRuleSource(RuleSource source) async {
    final db = await _getDb();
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
  }

  Future<void> deleteRuleSource(String id) async {
    final db = await _getDb();
    await db.delete('hk_rule_sources', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setActiveRuleSource(String id) async {
    final db = await _getDb();
    await db.transaction((txn) async {
      await txn.update('hk_rule_sources', {'is_active': 0});
      await txn.update(
        'hk_rule_sources',
        {'is_active': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<void> clearAllRuleSources() async {
    final db = await _getDb();
    await db.delete('hk_rule_sources');
  }
}
