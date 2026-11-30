import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule_source.dart';

/// 规则 SWR 首帧快照缓存与规则订阅源 (hk_rule_cache / hk_rule_sources) 数据访问对象
class CacheAndSourceDao {
  final Future<Database> Function() _getDb;
  final bool Function(dynamic error) _isMisuseException;
  final Future<String> Function()? _getDeviceId;
  final Future<void> Function(
    String tableName,
    String entityId, {
    String entityTitle,
    DatabaseExecutor? executor,
    String? deviceId,
  })? _recordTombstone;
  final VoidCallback? _onUserDataChanged;

  const CacheAndSourceDao(
    this._getDb, {
    required bool Function(dynamic error) isMisuseException,
    Future<String> Function()? getDeviceId,
    Future<void> Function(
      String tableName,
      String entityId, {
      String entityTitle,
      DatabaseExecutor? executor,
      String? deviceId,
    })? recordTombstone,
    VoidCallback? onUserDataChanged,
  })  : _isMisuseException = isMisuseException,
        _getDeviceId = getDeviceId,
        _recordTombstone = recordTombstone,
        _onUserDataChanged = onUserDataChanged;

  // ==========================================
  // --- 1. 规则 SWR 零秒首帧高速缓存 ---
  // ==========================================

  Future<void> saveRuleCache(
    String cacheKey,
    String ruleTitle,
    String itemsJson, {
    String? fingerprint,
  }) async {
    final db = await _getDb();
    final values = <String, dynamic>{
      'cache_key': cacheKey,
      'rule_title': ruleTitle,
      'items_json': itemsJson,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'fingerprint': fingerprint ?? '',
    };
    try {
      await db.insert('hk_rule_cache', values, conflictAlgorithm: ConflictAlgorithm.replace);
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
        await db.insert('hk_rule_cache', values, conflictAlgorithm: ConflictAlgorithm.replace);
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> getRuleCache(
    String cacheKey, {
    String? expectedFingerprint,
    Duration maxAge = const Duration(minutes: 30),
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
      debugPrint('[AppDatabase] 规则快照已超过保质期 ($age ms)，自动失效');
      unawaited(clearRuleCache(cacheKey));
      return null;
    }

    if (expectedFingerprint != null && expectedFingerprint.isNotEmpty) {
      final cachedFp = record['fingerprint']?.toString();
      if (cachedFp != null && cachedFp.isNotEmpty && cachedFp != expectedFingerprint) {
        debugPrint('[AppDatabase] 规则指纹已变更 ($cachedFp -> $expectedFingerprint)，旧缓存立即失效');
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

  Future<int> getRuleCacheCount() async {
    final db = await _getDb();
    try {
      final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM hk_rule_cache');
      if (res.isNotEmpty && res.first['cnt'] != null) {
        return (res.first['cnt'] as num).toInt();
      }
    } catch (_) {}
    return 0;
  }

  Future<void> clearAllRuleCaches() async {
    final db = await _getDb();
    try {
      await db.delete('hk_rule_cache');
    } catch (_) {}
  }

  // ==========================================
  // --- 2. 规则订阅源 / 资源仓库持久化 ---
  // ==========================================

  Future<List<RuleSource>> getRuleSources() async {
    final db = await _getDb();
    try {
      final maps = await db.query('hk_rule_sources', orderBy: 'is_active DESC, created_at DESC');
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
        final maps = await db.query('hk_rule_sources', orderBy: 'is_active DESC, created_at DESC');
        return maps.map((m) => RuleSource.fromMap(m)).toList();
      } catch (_) {
        return [];
      }
    }
  }

  Future<RuleSource?> getActiveRuleSource() async {
    final db = await _getDb();
    try {
      final maps = await db.query('hk_rule_sources', where: 'is_active = 1', limit: 1);
      if (maps.isNotEmpty) {
        return RuleSource.fromMap(maps.first);
      }
      return null;
    } catch (e) {
      if (_isMisuseException(e)) rethrow;
      debugPrint('[AppDatabase] getActiveRuleSource query error: $e');
      return null;
    }
  }

  Future<void> addRuleSource(RuleSource source) async {
    final db = await _getDb();
    final now = DateTime.now().millisecondsSinceEpoch;
    final devId = await _getDeviceId?.call() ?? '';
    await db.transaction((txn) async {
      if (source.isActive) {
        await txn.update('hk_rule_sources', {'is_active': 0, 'updated_at': now});
      }
      await txn.insert(
        'hk_rule_sources',
        {...source.toMap(), 'updated_at': now, 'is_deleted': 0, 'device_id': devId},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    _onUserDataChanged?.call();
  }

  Future<void> updateRuleSource(RuleSource source) async {
    final db = await _getDb();
    final now = DateTime.now().millisecondsSinceEpoch;
    final devId = await _getDeviceId?.call() ?? '';
    await db.transaction((txn) async {
      if (source.isActive) {
        await txn.update(
          'hk_rule_sources',
          {'is_active': 0, 'updated_at': now},
          where: 'id != ?',
          whereArgs: [source.id],
        );
      }
      await txn.update(
        'hk_rule_sources',
        {...source.toMap(), 'updated_at': now, 'is_deleted': 0, 'device_id': devId},
        where: 'id = ?',
        whereArgs: [source.id],
      );
    });
    _onUserDataChanged?.call();
  }

  Future<void> deleteRuleSource(String id) async {
    final db = await _getDb();
    final existing = await db.query('hk_rule_sources', columns: ['name'], where: 'id = ?', whereArgs: [id], limit: 1);
    final name = existing.isNotEmpty ? existing.first['name']?.toString() ?? '' : '';
    await db.delete('hk_rule_sources', where: 'id = ?', whereArgs: [id]);
    await _recordTombstone?.call('hk_rule_sources', id, entityTitle: name);
    _onUserDataChanged?.call();
  }

  Future<void> setActiveRuleSource(String id) async {
    final db = await _getDb();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update('hk_rule_sources', {'is_active': 0, 'updated_at': now});
      await txn.update(
        'hk_rule_sources',
        {'is_active': 1, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _onUserDataChanged?.call();
  }

  Future<void> clearAllRuleSources() async {
    final db = await _getDb();
    final existing = await db.query('hk_rule_sources', columns: ['id', 'name']);
    await db.delete('hk_rule_sources');
    for (final row in existing) {
      final sid = row['id']?.toString() ?? '';
      if (sid.isEmpty) continue;
      await _recordTombstone?.call('hk_rule_sources', sid, entityTitle: row['name']?.toString() ?? '');
    }
    if (existing.isNotEmpty) _onUserDataChanged?.call();
  }
}
