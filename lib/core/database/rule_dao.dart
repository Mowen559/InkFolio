import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import '../engine/builtin_meta_templates.dart';
import 'database_schema_migrator.dart';
import 'rule_batch_upsert_helper.dart';
import 'rule_dao_memory_cache.dart';
import 'rule_dao_resilient_loader.dart';
import 'sync_tombstone_helper.dart';

/// 视界小程序规则数据访问对象 (RuleDao)
/// 负责规则增删改查、内存缓存、元模板自动注册、墓碑同步与分组管理
class RuleDao {
  final Future<Database> Function() _getDb;
  final Future<void> Function(Database db) _ensureTableColumns;
  final Future<void> Function(String key, String value) _putVar;
  final Future<String?> Function(String key) _getVar;
  final Future<String> Function()? _getDeviceId;
  final Future<void> Function(String keyOrId)? _clearRuleCache;
  final Future<void> Function(String ruleTitle)? _cleanupRuleScopedState;
  final VoidCallback? _onUserDataChanged;

  RuleDao(
    this._getDb, {
    required Future<void> Function(Database db) ensureTableColumns,
    required Future<void> Function(String key, String value) putVar,
    required Future<String?> Function(String key) getVar,
    Future<String> Function()? getDeviceId,
    Future<void> Function(String keyOrId)? clearRuleCache,
    Future<void> Function(String ruleTitle)? cleanupRuleScopedState,
    VoidCallback? onUserDataChanged,
  })  : _ensureTableColumns = ensureTableColumns,
        _putVar = putVar,
        _getVar = getVar,
        _getDeviceId = getDeviceId,
        _clearRuleCache = clearRuleCache,
        _cleanupRuleScopedState = cleanupRuleScopedState,
        _onUserDataChanged = onUserDataChanged;

  static final Map<String, HikerRule> _titleRuleCache = {};
  static bool _allRulesLoaded = false;
  static int ruleCacheEpoch = 0;
  static String? lastLoadWarning;

  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function(Database db)?
      testQueryAllRules;
  @visibleForTesting
  static Future<HikerRule?> Function(Database db, String id)?
      testReadWholeRowById;

  static HikerRule? getCachedRuleByTitle(String title) => _titleRuleCache[title];
  static List<HikerRule>? fastAllRules(int dbEpoch) =>
      testQueryAllRules != null ? null : RuleDaoMemoryCache.getAllRules(dbEpoch, ruleCacheEpoch);
  static List<HikerRule>? fastAllMetadata(int dbEpoch) =>
      RuleDaoMemoryCache.getAllMetadata(dbEpoch, ruleCacheEpoch);
  static List<HikerRule>? fastProjectionMetadata(int dbEpoch) =>
      RuleDaoMemoryCache.getProjectionMetadata(dbEpoch, ruleCacheEpoch);
  static HikerRule? fastByTitle(String title) =>
      (testReadWholeRowById != null || testQueryAllRules != null) ? null : _titleRuleCache[title];
  static HikerRule? fastById(int dbEpoch, String id) =>
      testReadWholeRowById != null ? null : RuleDaoMemoryCache.getById(dbEpoch, ruleCacheEpoch, id);

  static Set<String>? get loadedRuleTitlesSnapshot =>
      _allRulesLoaded ? Set<String>.unmodifiable(_titleRuleCache.keys) : null;

  static List<HikerRule>? get loadedRulesSnapshot => _allRulesLoaded
      ? List<HikerRule>.unmodifiable(_titleRuleCache.values)
      : null;

  /// 清空规则实体内存缓存
  static void clearMemoryRuleCache() {
    _allRulesLoaded = false;
    lastLoadWarning = null;
    ruleCacheEpoch++;
    _titleRuleCache.clear();
    RuleDaoMemoryCache.clear();
  }

  Future<HikerRule> _normalizeAndCacheRule(Database db, HikerRule rule) async {
    var r = rule;
    if (r.pages != null && r.pages!.contains('marks.length')) {
      final cleanedPages = RuleDaoMemoryCache.cleanDuplicateHsCode(r.pages!);
      if (cleanedPages != r.pages) {
        r = r.copyWith(pages: cleanedPages);
        unawaited(db.update('hk_rules', {'pages': cleanedPages}, where: 'id = ?', whereArgs: [r.id]));
      }
    }
    _titleRuleCache[r.title] = r;
    if (RuleDaoMemoryCache.shouldRegisterMetaTemplate(r)) BuiltinMetaTemplateRegistry.instance.registerTemplate(r);
    return r;
  }

  // ==========================================
  // --- 1. 规则 CRUD ---
  // ==========================================

  Future<List<HikerRule>> getAllRules({int dbEpoch = 0}) async {
    if (testQueryAllRules == null) {
      final cached = RuleDaoMemoryCache.getAllRules(dbEpoch, ruleCacheEpoch);
      if (cached != null) return cached;
    }
    final db = await _getDb();
    lastLoadWarning = null;
    try {
      final result = testQueryAllRules != null
          ? await testQueryAllRules!(db)
          : await RuleDaoResilientLoader.queryRulesBatched(db,
              orderBy: 'create_time DESC');
      final outcome = await RuleDaoResilientLoader.parseRowsIsolated(
        db,
        result,
        _normalizeAndCacheRule,
      );
      if (outcome.skippedCount > 0) {
        lastLoadWarning = '有 ${outcome.skippedCount} 条异常规则未能解析，已自动隔离跳过';
      }
      _allRulesLoaded = true;
      if (testQueryAllRules == null) {
        RuleDaoMemoryCache.putAllRules(dbEpoch, ruleCacheEpoch, outcome.rules);
      }
      return outcome.rules;
    } catch (e) {
      if (RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) {
        debugPrint('[RuleDao] 遇到 CursorWindow/超限异常，启动逐行分段容错加载: $e');
        final outcome =
            await RuleDaoResilientLoader.loadRowByRowWithChunkFallback(
          db,
          readWholeRowById: (id) => _readRawRuleById(db, id),
          normalizeAndCache: _normalizeAndCacheRule,
        );
        if (outcome.skippedCount > 0) {
          lastLoadWarning = '有 ${outcome.skippedCount} 条超限或损坏规则未能加载，其余规则已恢复';
        }
        _allRulesLoaded = true;
        return outcome.rules;
      }
      rethrow;
    }
  }

  /// 轻元数据列表查询（不加载 find_rule/pages/source_json 等大字段，供管理页/查重使用）
  Future<List<HikerRule>> getAllRuleMetadata({int dbEpoch = 0}) async {
    final cached = RuleDaoMemoryCache.getAllMetadata(dbEpoch, ruleCacheEpoch);
    if (cached != null) return cached;
    final db = await _getDb();
    final loaded = await RuleDaoResilientLoader.loadAllRuleMetadata(db);
    RuleDaoMemoryCache.putAllMetadata(dbEpoch, ruleCacheEpoch, loaded);
    return loaded;
  }

  Future<List<HikerRule>> getRuleSourceProjectionMetadata({int dbEpoch = 0}) async {
    final cached = RuleDaoMemoryCache.getProjectionMetadata(dbEpoch, ruleCacheEpoch);
    if (cached != null) return cached;
    final db = await _getDb();
    final loaded = await RuleDaoResilientLoader.loadRuleSourceProjectionMetadata(db);
    RuleDaoMemoryCache.putProjectionMetadata(dbEpoch, ruleCacheEpoch, loaded);
    return loaded;
  }

  Future<HikerRule?> _readRawRuleById(Database db, String id) async {
    if (testReadWholeRowById != null) {
      return await testReadWholeRowById!(db, id);
    }
    final maps =
        await db.query('hk_rules', where: 'id = ?', whereArgs: [id], limit: 1);
    return maps.isNotEmpty ? HikerRule.fromMap(maps.first) : null;
  }

  Future<HikerRule?> getRuleByTitle(String title) async {
    final cached = _titleRuleCache[title];
    if (cached != null && testReadWholeRowById == null && testQueryAllRules == null) {
      return cached;
    }
    final db = await _getDb();
    try {
      var maps = await db.query('hk_rules',
          where: 'title = ? AND (is_deleted IS NULL OR is_deleted = 0)',
          whereArgs: [title],
          orderBy: 'updated_at DESC');
      if (maps.isEmpty) {
        maps = await db.query('hk_rules', where: 'title = ?', whereArgs: [title], orderBy: 'updated_at DESC');
      }
      if (maps.isNotEmpty) {
        return _normalizeAndCacheRule(db, HikerRule.fromMap(maps.first));
      }
      _titleRuleCache.remove(title);
      return null;
    } catch (e) {
      if (RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) {
        final idRows = await db.query('hk_rules',
            columns: ['id'], where: 'title = ?', whereArgs: [title], limit: 1);
        if (idRows.isNotEmpty) {
          final id = idRows.first['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            final chunked =
                await RuleDaoResilientLoader.loadSingleRuleChunked(db, id);
            if (chunked != null) return _normalizeAndCacheRule(db, chunked);
          }
        }
      }
      rethrow;
    }
  }

  Future<HikerRule?> getRuleById(String id, {int dbEpoch = 0}) async {
    if (testReadWholeRowById == null) {
      final cached = RuleDaoMemoryCache.getById(dbEpoch, ruleCacheEpoch, id);
      if (cached != null) return cached;
    }
    final db = await _getDb();
    try {
      final raw = await _readRawRuleById(db, id);
      if (raw == null) return null;
      final normalized = await _normalizeAndCacheRule(db, raw);
      if (testReadWholeRowById == null) {
        RuleDaoMemoryCache.putById(dbEpoch, ruleCacheEpoch, normalized);
      }
      return normalized;
    } catch (e) {
      if (RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) {
        final chunked =
            await RuleDaoResilientLoader.loadSingleRuleChunked(db, id);
        return chunked != null
            ? await _normalizeAndCacheRule(db, chunked)
            : null;
      }
      rethrow;
    }
  }

  Future<int> insertOrUpdateRule(HikerRule rule) async {
    _titleRuleCache[rule.title] = rule;
    ruleCacheEpoch++;
    if (RuleDaoMemoryCache.shouldRegisterMetaTemplate(rule)) BuiltinMetaTemplateRegistry.instance.registerTemplate(rule);
    final clearRuleCache = _clearRuleCache;
    if (clearRuleCache != null) {
      await clearRuleCache(rule.id);
      await clearRuleCache(rule.title);
    }
    final db = await _getDb();
    final colNames =
        await RuleBatchUpsertHelper.resolveRuleColumns(db, _ensureTableColumns);
    final cleanMap = RuleBatchUpsertHelper.buildCleanRowMap(
      rule,
      colNames,
      DateTime.now().millisecondsSinceEpoch,
    );

    try {
      final res = await db.insert('hk_rules', cleanMap,
          conflictAlgorithm: ConflictAlgorithm.replace);
      if (rule.title.trim().isNotEmpty) {
        await db.delete('hk_rules', where: 'title = ? AND id != ?', whereArgs: [rule.title, rule.id]);
      }
      await SyncTombstoneHelper.clearTombstonesForRule(db, rule.id, rule.title);
      _onUserDataChanged?.call();
      return res;
    } catch (e) {
      final match = RegExp(r'table hk_rules has no column named (\w+)')
          .firstMatch(e.toString());
      if (match != null) {
        final missingCol = match.group(1)!;
        try {
          await db
              .execute('ALTER TABLE hk_rules ADD COLUMN "$missingCol" TEXT');
          DatabaseSchemaMigrator.cachedRuleColumns?.add(missingCol);
          cleanMap[missingCol] = rule.toMap()[missingCol];
          final res = await db.insert('hk_rules', cleanMap,
              conflictAlgorithm: ConflictAlgorithm.replace);
          await SyncTombstoneHelper.clearTombstonesForRule(
              db, rule.id, rule.title);
          _onUserDataChanged?.call();
          return res;
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 单事务批量写入/更新规则列表，避免逐条开事务与重复通知开销
  Future<int> insertOrUpdateRulesBatch(List<HikerRule> rules) async {
    if (rules.isEmpty) return 0;
    if (rules.length == 1) return insertOrUpdateRule(rules.first);
    final db = await _getDb();
    final count = await RuleBatchUpsertHelper.upsertBatch(
      db,
      rules,
      ensureTableColumns: _ensureTableColumns,
    );
    for (final rule in rules) {
      if (rule.title.trim().isNotEmpty) {
        await db.delete('hk_rules', where: 'title = ? AND id != ?', whereArgs: [rule.title, rule.id]);
      }
      _titleRuleCache[rule.title] = rule;
      if (RuleDaoMemoryCache.shouldRegisterMetaTemplate(rule)) BuiltinMetaTemplateRegistry.instance.registerTemplate(rule);
      final clearRuleCache = _clearRuleCache;
      if (clearRuleCache != null) {
        await clearRuleCache(rule.id);
        await clearRuleCache(rule.title);
      }
    }
    ruleCacheEpoch++;
    _onUserDataChanged?.call();
    return count;
  }

  Future<int> deleteRule(String id) async {
    _titleRuleCache.removeWhere((_, r) => r.id == id || r.title == id);
    ruleCacheEpoch++;
    final getDeviceId = _getDeviceId;
    final devId = getDeviceId != null ? await getDeviceId() : '';
    final db = await _getDb();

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

    int count =
        await db.delete('hk_rules', where: 'id = ?', whereArgs: [actualId]);
    if (count == 0 && title.isNotEmpty) {
      count =
          await db.delete('hk_rules', where: 'title = ?', whereArgs: [title]);
    }
    if (count > 0) {
      await _insertRuleTombstone(db, actualId, title, devId);
      final clearRuleCache = _clearRuleCache;
      if (clearRuleCache != null) {
        await clearRuleCache(actualId);
        if (title.isNotEmpty) await clearRuleCache(title);
      }
      if (title.isNotEmpty) {
        await _cleanupRuleScopedState?.call(title);
      }
      _onUserDataChanged?.call();
    }
    return count;
  }

  /// 批量删除小程序规则 (单条 SQL 高效批处理并记录多端同步墓碑)
  Future<int> deleteRules(Iterable<String> ids) async {
    final idList = ids.where((id) => id.trim().isNotEmpty).toList();
    if (idList.isEmpty) return 0;

    _titleRuleCache.removeWhere(
        (_, r) => idList.contains(r.id) || idList.contains(r.title));
    ruleCacheEpoch++;
    final getDeviceId = _getDeviceId;
    final devId = getDeviceId != null ? await getDeviceId() : '';
    final db = await _getDb();

    int count = 0;
    var existing = <Map<String, Object?>>[];
    await db.transaction((txn) async {
      final placeholders = List.filled(idList.length, '?').join(',');
      existing = await txn.query(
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
        for (final row in existing) {
          await _insertRuleTombstone(
            txn,
            row['id']?.toString() ?? '',
            row['title']?.toString() ?? '',
            devId,
          );
        }
      }
    });

    if (count > 0) {
      final clearRuleCache = _clearRuleCache;
      for (final row in existing) {
        final actualId = row['id']?.toString() ?? '';
        final title = row['title']?.toString() ?? '';
        if (clearRuleCache != null) {
          if (actualId.isNotEmpty) await clearRuleCache(actualId);
          if (title.isNotEmpty) await clearRuleCache(title);
        }
        if (title.isNotEmpty) {
          await _cleanupRuleScopedState?.call(title);
        }
      }
      _onUserDataChanged?.call();
    }
    return count;
  }

  Future<void> _insertRuleTombstone(DatabaseExecutor exec, String entityId, String title, String devId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      await exec.insert('hk_sync_tombstones', {
        'id': 'hk_rules_${entityId}_$now',
        'table_name': 'hk_rules',
        'entity_id': entityId,
        'entity_title': title,
        'deleted_at': now,
        'device_id': devId,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  Future<void> setActiveRuleId(String ruleId) => _putVar('__system_active_rule_id__', ruleId);
  Future<String?> getActiveRuleId() => _getVar('__system_active_rule_id__');

  static const List<String> builtinStandardGroups = ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具', '默认'];
  static const String _customGroupsStorageKey = '__hiker_custom_rule_groups__';

  Future<int> updateRuleGroup(String ruleId, String newGroup) async {
    final cleanGroup = newGroup.trim().isEmpty ? '默认' : newGroup.trim();
    final db = await _getDb();
    if (DatabaseSchemaMigrator.cachedRuleColumns == null ||
        DatabaseSchemaMigrator.cachedRuleColumns!.isEmpty) {
      await _ensureTableColumns(db);
    }
    final count = await db.update(
      'hk_rules',
      {
        'rule_group': cleanGroup,
        'updated_at': DateTime.now().millisecondsSinceEpoch
      },
      where: 'id = ?',
      whereArgs: [ruleId],
    );
    if (count > 0) {
      ruleCacheEpoch++;
      for (final entry in _titleRuleCache.entries) {
        if (entry.value.id == ruleId) {
          _titleRuleCache[entry.key] = entry.value.copyWith(group: cleanGroup);
          break;
        }
      }
      _onUserDataChanged?.call();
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

  Future<bool> deleteCustomRuleGroup(String groupName,
      {bool deleteRules = false}) async {
    final name = groupName.trim();
    if (builtinStandardGroups.contains(name) || name == '全部') {
      return false;
    }
    final db = await _getDb();
    if (deleteRules) {
      final rulesInGroup = await db.query('hk_rules',
          columns: ['id'], where: 'rule_group = ?', whereArgs: [name]);
      final ids = rulesInGroup.map((r) => r['id'].toString()).toList();
      if (ids.isNotEmpty) {
        await this.deleteRules(ids);
      }
    } else {
      final changed = await db.update(
        'hk_rules',
        {'rule_group': '默认'},
        where: 'rule_group = ?',
        whereArgs: [name],
      );
      if (changed > 0) ruleCacheEpoch++;
      for (final entry in _titleRuleCache.entries) {
        if (entry.value.group == name) {
          _titleRuleCache[entry.key] = entry.value.copyWith(group: '默认');
        }
      }
    }
    final current = await getCustomRuleGroups();
    if (current.remove(name)) {
      await _putVar(_customGroupsStorageKey, jsonEncode(current));
    }
    return true;
  }

  Future<List<String>> getAllRuleGroups() async {
    final db = await _getDb();
    final Set<String> groupSet = {...builtinStandardGroups};
    groupSet.addAll(await getCustomRuleGroups());

    try {
      final rows = await db.rawQuery('SELECT DISTINCT rule_group FROM hk_rules');
      for (final r in rows) {
        final g = r['rule_group']?.toString().trim();
        if (g != null && g.isNotEmpty && g != '全部') groupSet.add(g);
      }
    } catch (_) {}
    final ordered = <String>[];
    for (final std in const ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具']) {
      ordered.add(std);
      groupSet.remove(std);
    }
    groupSet..remove('默认')..remove('全部');
    return [...ordered, ...(groupSet.toList()..sort()), '默认'];
  }
}
