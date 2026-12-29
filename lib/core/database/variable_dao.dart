import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../engine/sandbox/hiker_storage_bridge.dart';
import '../sync/sync_storage_filter.dart';
import 'resilient_table_loader.dart';

/// 规则变量隔离持久化数据访问对象 (VariableDao)
/// 负责 storage0、规则独立命名空间变量 (ruleTitle@key)、规则 config 与听书断点记忆
class VariableDao {
  final Future<Database> Function() _getDb;
  final VoidCallback? onUserDataChanged;

  const VariableDao(this._getDb, {this.onUserDataChanged});

  static final Map<String, String?> _kvReadCache = {};
  static int _kvCacheDbEpoch = -1;
  static bool? _storageHasUpdatedAtCol;
  static const int _maxKvCacheEntries = 512;
  static const int _maxKvCacheValueLen = 256 * 1024;

  static void syncCacheEpoch(int dbEpoch) {
    if (_kvCacheDbEpoch != dbEpoch) {
      _kvReadCache.clear();
      _storageHasUpdatedAtCol = null;
      _kvCacheDbEpoch = dbEpoch;
    }
  }

  static Future<bool> hasStorageUpdatedAtColumn(DatabaseExecutor db) async {
    final cached = _storageHasUpdatedAtCol;
    if (cached != null) return cached;
    try {
      final cols = await db.rawQuery('PRAGMA table_info(hk_storage)');
      final exists = cols.any((c) => c['name']?.toString() == 'updated_at');
      _storageHasUpdatedAtCol = exists;
      return exists;
    } catch (_) {
      return false;
    }
  }

  static void invalidateReadCache([String? key]) =>
      key == null ? _kvReadCache.clear() : _kvReadCache.remove(key);

  static bool tryGetCachedVar(String key, int dbEpoch, void Function(String?) out) {
    syncCacheEpoch(dbEpoch);
    if (!_kvReadCache.containsKey(key)) return false;
    out(_kvReadCache[key]);
    return true;
  }

  static void _storeCachedVar(String key, String? value) {
    if (value != null && value.length > _maxKvCacheValueLen) {
      _kvReadCache.remove(key);
      return;
    }
    if (_kvReadCache.length >= _maxKvCacheEntries) {
      _kvReadCache.remove(_kvReadCache.keys.first);
    }
    _kvReadCache[key] = value;
  }

  /// 写入或更新变量 (key-value)，并同步刷新内存缓存
  Future<void> putVar(String key, String value) async {
    final db = await _getDb();
    try {
      final strVal = value.toString();
      final now = DateTime.now().millisecondsSinceEpoch;
      final includeUpdatedAt = await hasStorageUpdatedAtColumn(db);
      HikerStorageBridge.updateVarMemoryCache(key, strVal);
      _storeCachedVar(key, strVal);
      await db.insert(
        'hk_storage',
        {
          'storage_key': key,
          'storage_value': strVal,
          'update_time': now,
          if (includeUpdatedAt) 'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (!SyncStorageFilter.isLocalOnlyStorageKey(key)) {
        onUserDataChanged?.call();
      }
    } catch (e) {
      debugPrint('[AppDatabase] putVar $key 失败: $e');
      rethrow;
    }
  }

  /// 获取单个变量
  Future<String?> getVar(String key) async {
    if (_kvReadCache.containsKey(key)) return _kvReadCache[key];
    final db = await _getDb();
    final maps = await db.query(
      'hk_storage',
      columns: ['storage_value'],
      where: 'storage_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    final val = maps.isNotEmpty ? maps.first['storage_value'] as String? : null;
    _storeCachedVar(key, val);
    return val;
  }

  /// 获取特定小程序规则的持久化 config 配置字典
  Future<Map<String, dynamic>> getRuleConfig(String ruleTitle) async {
    final title = ruleTitle.trim();
    if (title.isEmpty) return {};
    try {
      final str = await getVar('__rule_config__:$title');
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
      await putVar('__rule_config__:$title', jsonEncode(config));
    } catch (e) {
      debugPrint('[AppDatabase] saveRuleConfig 失败: $e');
    }
  }

  /// 听书章节断点记忆：保存特定书籍特定章节的播放进度 (毫秒)
  Future<void> saveAudiobookProgress(String bookId, int chapterIndex, int positionMs) async {
    try {
      await putVar('audiobook_pos_${bookId}_$chapterIndex', positionMs.toString());
      await putVar(
        'audiobook_last_$bookId',
        jsonEncode({
          'chapterIndex': chapterIndex,
          'positionMs': positionMs,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (e) {
      debugPrint('[AppDatabase] 保存听书断点进度失败 (安全静默降级): $e');
    }
  }

  /// 听书章节断点记忆：读取特定书籍特定章节的播放进度 (毫秒)
  Future<int> getAudiobookProgress(String bookId, int chapterIndex) async {
    try {
      final val = await getVar('audiobook_pos_${bookId}_$chapterIndex');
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
      final val = await getVar('audiobook_last_$bookId');
      if (val != null) {
        return jsonDecode(val) as Map<String, dynamic>?;
      }
    } catch (e) {
      debugPrint('[AppDatabase] 读取听书最后收听记录失败: $e');
    }
    return null;
  }

  /// 获取指定前缀的所有变量 (用于 JS 沙箱快速预热缓存)
  Future<Map<String, String>> getVarsByPrefix(String prefix) async {
    final db = await _getDb();
    final maps = await ResilientTableLoader.queryStorageSafe(
      db,
      columns: const ['storage_key', 'storage_value'],
      where: 'storage_key LIKE ?',
      whereArgs: ['$prefix%'],
    );
    return _rowsToStringMap(maps);
  }

  static String _escapeSqlLike(String input) => input
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');

  /// 按当前规则作用域按需预加载变量切片（隔离他规巨型快照与历史 writeFile 冗余镜像，并保留合集子站点变量）
  Future<Map<String, String>> getScopedVars(
    String ruleTitle, {
    int maxUnscopedBytes = 65536,
  }) async {
    final db = await _getDb();
    final cleanTitle = ruleTitle.trim();
    final escapedPrefix = cleanTitle.isNotEmpty ? '${_escapeSqlLike(cleanTitle)}@%' : '';
    final ruleConfigKey = cleanTitle.isNotEmpty ? '__rule_config__:$cleanTitle' : '';
    final subRulesKey = cleanTitle.isNotEmpty ? '__subrules__:$cleanTitle' : '';
    final subClauses = <String>[];
    final extraArgs = <Object>[];
    if (subRulesKey.isNotEmpty) {
      final subRows = await db.rawQuery(
        'SELECT storage_value FROM hk_storage WHERE storage_key = ? LIMIT 1',
        [subRulesKey],
      );
      if (subRows.isNotEmpty) {
        try {
          final decoded = jsonDecode(subRows.first['storage_value']?.toString() ?? '[]');
          if (decoded is List) {
            for (final item in decoded) {
              final s = item.toString().trim();
              if (s.isNotEmpty) {
                subClauses.add("(storage_key LIKE ? ESCAPE '\\' AND LENGTH(storage_value) <= ?)");
                extraArgs.add('${_escapeSqlLike(s)}@%');
                extraArgs.add(maxUnscopedBytes);
              }
            }
          }
        } catch (_) {}
      }
    }
    final subSql = subClauses.isEmpty ? '' : ' OR ${subClauses.join(' OR ')}';
    final scopedWhere = '''
      storage_key NOT LIKE 'hiker://%'
        AND storage_key NOT LIKE '%@hiker://%'
        AND storage_key NOT LIKE 'file://%'
        AND storage_key NOT LIKE '%@file://%'
        AND (
          storage_key LIKE '__public__@%'
          OR storage_key LIKE '__public__:%'
          OR (? != '' AND (storage_key LIKE ? ESCAPE '\\' OR storage_key = ? OR storage_key = ?))
          OR (
            instr(storage_key, '@') = 0
            AND storage_key NOT LIKE '__rule_config__:%'
            AND storage_key NOT LIKE '__subrules__:%'
            AND LENGTH(storage_value) <= ?
            AND NOT EXISTS (
              SELECT 1 FROM hk_storage s2
              WHERE instr(s2.storage_key, '@') > 0
                AND substr(s2.storage_key, instr(s2.storage_key, '@') + 1) = hk_storage.storage_key
            )
          )$subSql
        )
    ''';
    final maps = await ResilientTableLoader.queryStorageSafe(
      db,
      columns: const ['storage_key', 'storage_value'],
      where: scopedWhere,
      whereArgs: [cleanTitle, escapedPrefix, ruleConfigKey, subRulesKey, maxUnscopedBytes, ...extraArgs],
    );
    return _rowsToStringMap(maps);
  }

  /// 清理历史 writeFile 误写入 `hk_storage` 的文件路径内容冗余镜像
  Future<int> purgeLegacyFileMirrorVars() async {
    final db = await _getDb();
    return db.delete(
      'hk_storage',
      where: "storage_key LIKE 'hiker://%' OR storage_key LIKE '%@hiker://%' OR storage_key LIKE 'file://%' OR storage_key LIKE '%@file://%'",
    );
  }

  /// 按 key 模糊关键字从 hk_storage 检索值列表（按内容长度降序，用于多线路详情快照穿透）
  Future<List<String>> findStorageValuesLike(String pattern, {int limit = 5}) async {
    final clean = pattern.trim();
    if (clean.isEmpty) return const [];
    final db = await _getDb();
    final escaped = _escapeSqlLike(clean);
    final maps = await db.rawQuery(
      '''
      SELECT storage_value FROM hk_storage
      WHERE storage_key LIKE ? ESCAPE '\\'
      ORDER BY LENGTH(storage_value) DESC
      LIMIT ?
      ''',
      ['%$escaped%', limit],
    );
    return maps
        .map((m) => m['storage_value']?.toString() ?? '')
        .where((v) => v.isNotEmpty)
        .toList();
  }

  /// 获取所有存储变量 (用于全量导出备份等场景)
  Future<Map<String, String>> getAllVars() async {
    final db = await _getDb();
    final maps = await ResilientTableLoader.queryStorageSafe(
      db,
      columns: const ['storage_key', 'storage_value'],
    );
    return _rowsToStringMap(maps);
  }

  static Map<String, String> _rowsToStringMap(List<Map<String, dynamic>> maps) {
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

  /// 清除单个变量
  Future<void> clearVar(String key) async {
    final db = await _getDb();
    HikerStorageBridge.clearVarMemoryCache(key);
    _kvReadCache.remove(key);
    await db.delete(
      'hk_storage',
      where: 'storage_key = ?',
      whereArgs: [key],
    );
  }

  static const List<String> transientSearchVarKeys = <String>[
    's',
    'refs',
    'sou',
    'searchTerms',
    'keyword',
    'word',
  ];

  /// 清理瞬态搜索关键词变量（覆盖 SQLite `hk_storage` 与 `HikerStorageBridge` 内存热缓存）
  /// 当 [ruleTitle] 为空时清理全量规则的瞬态搜索键；非空时清理指定规则作用域与无前缀全局键。
  Future<int> clearTransientSearchVars([String? ruleTitle]) async {
    final db = await _getDb();
    final cleanTitle = ruleTitle?.trim() ?? '';
    if (cleanTitle.isNotEmpty) {
      final keysToClear = <String>{
        ...transientSearchVarKeys,
        for (final k in transientSearchVarKeys) '$cleanTitle@$k',
      };
      HikerStorageBridge.removeMemoryKeys(keysToClear);
      for (final k in keysToClear) {
        _kvReadCache.remove(k);
      }
      final placeholders = List.filled(keysToClear.length, '?').join(', ');
      return db.delete(
        'hk_storage',
        where: 'storage_key IN ($placeholders)',
        whereArgs: keysToClear.toList(),
      );
    }

    final memKeys = HikerStorageBridge.snapshot.keys.where((k) {
      if (transientSearchVarKeys.contains(k)) return true;
      final atIdx = k.lastIndexOf('@');
      return atIdx >= 0 && transientSearchVarKeys.contains(k.substring(atIdx + 1));
    }).toList();
    HikerStorageBridge.removeMemoryKeys(memKeys);
    _kvReadCache.removeWhere((k, _) {
      if (transientSearchVarKeys.contains(k)) return true;
      final atIdx = k.lastIndexOf('@');
      return atIdx >= 0 && transientSearchVarKeys.contains(k.substring(atIdx + 1));
    });

    final whereClauses = <String>[];
    final args = <Object>[];
    for (final k in transientSearchVarKeys) {
      whereClauses.add('storage_key = ?');
      args.add(k);
      whereClauses.add("storage_key LIKE ? ESCAPE '\\'");
      args.add('%@${_escapeSqlLike(k)}');
    }
    return db.delete(
      'hk_storage',
      where: whereClauses.join(' OR '),
      whereArgs: args,
    );
  }

  /// 批量清理指定前缀的存储变量（同步清理常驻内存缓存，防止 Isolate 重新读回）
  Future<void> clearVarsByPrefix(String prefix) async {
    final db = await _getDb();
    HikerStorageBridge.clearVarsByPrefix(prefix);
    _kvReadCache.removeWhere((k, _) => k.startsWith(prefix));
    await db.delete(
      'hk_storage',
      where: 'storage_key LIKE ? ESCAPE \'\\\'',
      whereArgs: ['${_escapeSqlLike(prefix)}%'],
    );
  }

  /// 删除规则时彻底清理该规则作用域变量，避免同名规则重新导入后继承旧搜索 url/page 等内存或持久化状态
  Future<int> clearRuleScopedVars(String ruleTitle) async {
    final cleanTitle = ruleTitle.trim();
    if (cleanTitle.isEmpty) return 0;
    final db = await _getDb();
    HikerStorageBridge.clearRuleScopedMemory(cleanTitle);
    final esc = _escapeSqlLike(cleanTitle);
    bool inRuleScope(String k) =>
        k.startsWith('$cleanTitle@') ||
        k.startsWith('my:$cleanTitle:') ||
        k.startsWith('storage0:my:$cleanTitle:') ||
        k == '__rule_config__:$cleanTitle' ||
        k == '__subrules__:$cleanTitle';
    _kvReadCache.removeWhere((k, _) => inRuleScope(k));
    return db.delete(
      'hk_storage',
      where: "storage_key LIKE ? ESCAPE '\\' OR storage_key LIKE ? ESCAPE '\\' OR storage_key LIKE ? ESCAPE '\\' OR storage_key = ? OR storage_key = ?",
      whereArgs: [
        '$esc@%',
        'my:$esc:%',
        'storage0:my:$esc:%',
        '__rule_config__:$cleanTitle',
        '__subrules__:$cleanTitle',
      ],
    );
  }

  /// 自愈清理命中失效播放地址的规则私有缓存变量（覆盖 `<rule>@*`、`my:<rule>:*` 与内存热缓存）
  Future<int> clearRulePlayCachesForUrl(
    String ruleTitle,
    Iterable<String> failedUrls,
  ) async {
    final cleanTitle = ruleTitle.trim();
    if (cleanTitle.isEmpty) return 0;

    final needles = <String>{};
    for (final raw in failedUrls) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final uri = Uri.tryParse(trimmed);
      final unwrapped =
          (uri != null && uri.path == '/proxy' && (uri.queryParameters['url']?.isNotEmpty ?? false))
              ? uri.queryParameters['url']!.trim()
              : trimmed;
      final noHash = unwrapped.split('#').first.trim();
      if (noHash.length >= 12) needles.add(noHash);
    }

    await clearVarsByPrefix('$cleanTitle@bdjm_play_');
    await clearVarsByPrefix('my:$cleanTitle:bdjm_play_');
    if (needles.isEmpty) return 0;

    final removedMem = HikerStorageBridge.clearRuleVarsMatching(cleanTitle, needles);
    final db = await _getDb();
    final esc = _escapeSqlLike(cleanTitle);
    final rows = await db.query(
      'hk_storage',
      columns: ['storage_key', 'storage_value'],
      where: "storage_key LIKE ? ESCAPE '\\' OR storage_key LIKE ? ESCAPE '\\' OR storage_key LIKE ? ESCAPE '\\'",
      whereArgs: ['$esc@%', 'my:$esc:%', 'storage0:my:$esc:%'],
    );

    final matchedKeys = <String>{...removedMem};
    for (final row in rows) {
      final key = row['storage_key']?.toString() ?? '';
      final val = row['storage_value']?.toString() ?? '';
      if (key.isNotEmpty && needles.any((n) => val.contains(n))) {
        matchedKeys.add(key);
      }
    }
    if (matchedKeys.isEmpty) return 0;

    HikerStorageBridge.removeMemoryKeys(matchedKeys);
    for (final k in matchedKeys) {
      _kvReadCache.remove(k);
    }
    var deleted = 0;
    for (final key in matchedKeys) {
      deleted += await db.delete('hk_storage', where: 'storage_key = ?', whereArgs: [key]);
    }
    return deleted;
  }
}
