import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import 'database_schema_migrator.dart';
import 'sqlite_batch_query_helper.dart';

/// 规则表抗 CursorWindow 溢出与单行损坏隔离加载器
///
/// 职责：
/// 1. 统一识别 Android/桌面端各类 CursorWindow / RowTooBig / BLOB 超限异常（不区分大小写）；
/// 2. 批查询失败或单行超 2MB 时，采用「轻元数据先行 + 大字段 substr 分块拼接」绕开 CursorWindow 上限；
/// 3. 对单行反序列化或规范化失败做严格隔离，绝不因 1 条损坏规则拖垮整库展示。
class RuleDaoResilientLoader {
  RuleDaoResilientLoader._();

  static const int _chunkCharSize = 350000;

  static const List<String> _lightColumns = [
    'id',
    'title',
    'author',
    'version',
    'url',
    'col_type',
    'type',
    'class_name',
    'class_url',
    'search_url',
    'icon',
    'rule_group',
    'ua',
    'create_time',
  ];

  static const List<String> _heavyColumns = [
    'find_rule',
    'search_find',
    'detail_find_rule',
    'sdetail_find_rule',
    'preRule',
    'pages',
    'source_json',
  ];

  /// 识别全平台与各 Android ROM 的游标/行大小超限异常（大小写不敏感）
  static bool isCursorWindowOrTooBigError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('cursorwindow') ||
        msg.contains('cursor window') ||
        msg.contains('row too big') ||
        msg.contains('blobtoobig') ||
        msg.contains('sqlite_toobig');
  }

  /// 对整批查询结果执行逐行异常隔离转换，返回有效规则与跳过数
  static Future<({List<HikerRule> rules, int skippedCount})> parseRowsIsolated(
    Database db,
    List<Map<String, dynamic>> rows,
    Future<HikerRule> Function(Database db, HikerRule rule) normalizeAndCache,
  ) async {
    final list = <HikerRule>[];
    var skipped = 0;
    for (final row in rows) {
      try {
        final rule = HikerRule.fromMap(row);
        if (rule.title.trim().isEmpty && rule.id.trim().isEmpty) {
          skipped++;
          continue;
        }
        list.add(await normalizeAndCache(db, rule));
      } catch (e) {
        skipped++;
        final id = row['id']?.toString() ?? '';
        final title = row['title']?.toString() ?? '';
        debugPrint('[RuleDao] 跳过损坏规则行 id=$id title=$title: $e');
      }
    }
    return (rules: list, skippedCount: skipped);
  }

  /// 逐行恢复加载：先试单行读取，若仍命中 CursorWindow 则自动退化为元数据 + substr 分块拼接
  static Future<({List<HikerRule> rules, int skippedCount})>
      loadRowByRowWithChunkFallback(
    Database db, {
    required Future<HikerRule?> Function(String id) readWholeRowById,
    required Future<HikerRule> Function(Database db, HikerRule rule)
        normalizeAndCache,
  }) async {
    final idRows = await db.query('hk_rules',
        columns: ['id'], orderBy: 'create_time DESC');
    final availableCols = await _resolveRuleColumns(db);
    final list = <HikerRule>[];
    var skipped = 0;

    for (final row in idRows) {
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      try {
        HikerRule? rule;
        try {
          rule = await readWholeRowById(id);
        } catch (rowErr) {
          if (!isCursorWindowOrTooBigError(rowErr)) rethrow;
          rule =
              await loadSingleRuleChunked(db, id, availableCols: availableCols);
        }
        if (rule != null) {
          list.add(await normalizeAndCache(db, rule));
        }
      } catch (itemErr) {
        skipped++;
        debugPrint('[RuleDao] 跳过异常行【$id】: $itemErr');
      }
    }
    return (rules: list, skippedCount: skipped);
  }

  /// 按字节预算（默认 900 KiB / 批）分批查询 `hk_rules` 原始行数据
  ///
  /// 避免多条大规则在单次 `sqflite` 查询结果中累加引发 Android `MethodChannel` OOM；
  /// 若单行本身超过 2MB `CursorWindow` 上限，自动对单行切回「轻列 + substr 分块拼接」恢复。
  static Future<List<Map<String, dynamic>>> queryRulesBatched(
    DatabaseExecutor db, {
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int maxBatchBytes = SqliteBatchQueryHelper.defaultMaxBatchBytes,
    int maxBatchRows = SqliteBatchQueryHelper.defaultMaxBatchRows,
  }) async {
    final availableCols = await _resolveRuleColumns(db);
    final sizeCols = <String>[
      ..._heavyColumns.where(availableCols.contains),
      if (availableCols.contains('icon')) 'icon',
      if (availableCols.contains('url')) 'url',
    ];
    return SqliteBatchQueryHelper.queryTableBatched(
      db,
      table: 'hk_rules',
      keyColumn: 'id',
      sizeColumns: sizeCols,
      isTooBigError: isCursorWindowOrTooBigError,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      maxBatchBytes: maxBatchBytes,
      maxBatchRows: maxBatchRows,
      onBatchTooBig: (batchIds) => _loadRuleBatchRowByRow(
        db,
        batchIds: batchIds,
        availableCols: availableCols,
      ),
    );
  }

  static Future<List<Map<String, dynamic>>> _loadRuleBatchRowByRow(
    DatabaseExecutor db, {
    required List<Object?> batchIds,
    required Set<String> availableCols,
  }) async {
    final rows = <Map<String, dynamic>>[];
    for (final rawId in batchIds) {
      final id = rawId?.toString();
      if (id == null || id.isEmpty) continue;
      try {
        final single = await db.query(
          'hk_rules',
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (single.isNotEmpty) rows.add(single.first);
      } catch (rowErr) {
        if (!isCursorWindowOrTooBigError(rowErr)) rethrow;
        final recovered = await loadSingleRuleMapChunked(
          db,
          id,
          availableCols: availableCols,
        );
        if (recovered != null) rows.add(recovered);
      }
    }
    return rows;
  }

  /// 仅加载轻元数据列（排除 find_rule/pages/source_json 等大字段），用于列表展示与查重
  static Future<List<HikerRule>> loadAllRuleMetadata(Database db) async {
    return _loadRuleMetadata(db, projectionMarkers: false);
  }

  /// 资源投影只读取脚本是否存在及必要的 DeepApp 候选详情。
  static Future<List<HikerRule>> loadRuleSourceProjectionMetadata(
    Database db,
  ) async {
    final metadata = await _loadRuleMetadata(db, projectionMarkers: true);
    final deepApps = await _loadDeepAppsForProjection(db);
    final byId = {for (final rule in metadata) rule.id: rule};
    for (final rule in deepApps) {
      byId[rule.id] = rule;
    }
    return byId.values.toList(growable: false);
  }

  static Future<List<HikerRule>> _loadRuleMetadata(
    Database db, {
    required bool projectionMarkers,
  }) async {
    final availableCols = await _resolveRuleColumns(db);
    final selectLight = <String>[
      ..._lightColumns.where(availableCols.contains),
      if (projectionMarkers && availableCols.contains('find_rule'))
        "CASE WHEN length(trim(COALESCE(find_rule, ''))) = 0 THEN '' "
            "WHEN instr(find_rule, 'x5WebView') > 0 "
            "AND instr(find_rule, 'setResult') = 0 THEN 'x5WebView' "
            "ELSE '__present__' END AS find_rule",
      if (projectionMarkers && availableCols.contains('detail_find_rule'))
        "CASE WHEN length(trim(COALESCE(detail_find_rule, ''))) = 0 "
            "THEN '' ELSE '__present__' END AS detail_find_rule",
    ];
    if (selectLight.isEmpty) return const [];
    final orderClause =
        availableCols.contains('create_time') ? 'create_time DESC' : null;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final rows = await db.query('hk_rules',
          columns: selectLight, orderBy: orderClause);
      return rows
          .map(HikerRule.fromMap)
          .where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty)
          .toList();
    }
    final sizeCols = <String>[
      if (selectLight.contains('icon')) 'icon',
      if (selectLight.contains('url')) 'url',
    ];
    try {
      final rows = await SqliteBatchQueryHelper.queryTableBatched(
        db,
        table: 'hk_rules',
        keyColumn: 'id',
        sizeColumns: sizeCols,
        isTooBigError: isCursorWindowOrTooBigError,
        columns: selectLight,
        orderBy: orderClause,
      );
      return rows
          .map(HikerRule.fromMap)
          .where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty)
          .toList();
    } catch (e) {
      if (!isCursorWindowOrTooBigError(e)) rethrow;
      // 保留正常长度的 icon/url，仅跳过导致单行 CursorWindow 溢出的超长内联 Base64 字段
      final safeSelect = selectLight.map((c) {
        if (c == 'icon') {
          return "CASE WHEN length(\"icon\") <= 16384 THEN \"icon\" ELSE '' END AS icon";
        }
        if (c == 'url') {
          return "CASE WHEN length(\"url\") <= 16384 THEN \"url\" ELSE '' END AS url";
        }
        if (c.contains(' AS ')) return c;
        return '"$c"';
      }).join(', ');
      final orderClause = availableCols.contains('create_time')
          ? ' ORDER BY create_time DESC'
          : '';
      final rows =
          await db.rawQuery('SELECT $safeSelect FROM hk_rules$orderClause');
      return rows
          .map(HikerRule.fromMap)
          .where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty)
          .toList();
    }
  }

  static Future<List<HikerRule>> _loadDeepAppsForProjection(Database db) async {
    final availableCols = await _resolveRuleColumns(db);
    if (!availableCols.contains('source_json')) return const [];
    final conditions = <String>[
      if (availableCols.contains('type'))
        "LOWER(COALESCE(type, '')) = 'deep_app'",
      if (availableCols.contains('url')) "url LIKE 'deepapp://%'",
    ];
    if (conditions.isEmpty) return const [];
    final columns = <String>[
      'id',
      'title',
      'version',
      if (availableCols.contains('url')) 'url',
      if (availableCols.contains('type')) 'type',
      if (availableCols.contains('rule_group')) 'rule_group',
      'source_json',
    ];
    final orderClause =
        availableCols.contains('create_time') ? 'create_time DESC' : null;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final rows = await db.query(
        'hk_rules',
        columns: columns,
        where: conditions.join(' OR '),
        orderBy: orderClause,
      );
      return rows
          .map(HikerRule.fromMap)
          .where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty)
          .toList();
    }
    return SqliteBatchQueryHelper.queryTableBatched(
      db,
      table: 'hk_rules',
      keyColumn: 'id',
      sizeColumns: const ['source_json'],
      isTooBigError: isCursorWindowOrTooBigError,
      where: conditions.join(' OR '),
      columns: columns,
      orderBy: orderClause,
      maxBatchBytes: 256 * 1024,
      maxBatchRows: 8,
      onBatchTooBig: (ids) async {
        final rows = <Map<String, dynamic>>[];
        for (final id in ids) {
          try {
            rows.addAll(await db.query(
              'hk_rules',
              columns: columns,
              where: 'id = ?',
              whereArgs: [id],
              limit: 1,
            ));
          } catch (error) {
            if (!isCursorWindowOrTooBigError(error)) rethrow;
            // An unusually large app bundle must not make the source chooser fail.
            rows.addAll(await db.query(
              'hk_rules',
              columns:
                  columns.where((column) => column != 'source_json').toList(),
              where: 'id = ?',
              whereArgs: [id],
              limit: 1,
            ));
          }
        }
        return rows;
      },
    ).then((rows) => rows.map(HikerRule.fromMap).toList(growable: false));
  }

  /// 绕开单行 2MB CursorWindow 限制：先读轻列，再对超长大字段按 Unicode 字符分片拼接为原始行映射
  static Future<Map<String, dynamic>?> loadSingleRuleMapChunked(
    DatabaseExecutor db,
    String id, {
    Set<String>? availableCols,
  }) async {
    final cols = availableCols ?? await _resolveRuleColumns(db);
    final selectLight = _lightColumns.where(cols.contains).toList();
    if (selectLight.isEmpty) return null;

    final baseRows = await db.query('hk_rules',
        columns: selectLight, where: 'id = ?', whereArgs: [id], limit: 1);
    if (baseRows.isEmpty) return null;

    final merged = Map<String, dynamic>.from(baseRows.first);
    for (final col in _heavyColumns) {
      if (!cols.contains(col)) continue;
      merged[col] = await _readTextColumnChunked(db, id, col);
    }
    return merged;
  }

  /// 绕开单行 2MB CursorWindow 限制：先读轻列，再对超长大字段按 Unicode 字符分片拼接
  static Future<HikerRule?> loadSingleRuleChunked(
    DatabaseExecutor db,
    String id, {
    Set<String>? availableCols,
  }) async {
    final merged =
        await loadSingleRuleMapChunked(db, id, availableCols: availableCols);
    return merged == null ? null : HikerRule.fromMap(merged);
  }

  static Future<String?> _readTextColumnChunked(
      DatabaseExecutor db, String id, String col) async {
    final lenRows = await db.rawQuery(
        'SELECT length("$col") AS len FROM hk_rules WHERE id = ? LIMIT 1',
        [id]);
    if (lenRows.isEmpty) return null;
    final rawLen = lenRows.first['len'];
    if (rawLen == null) return null;
    final totalChars = (rawLen as num).toInt();
    if (totalChars <= 0) return '';

    if (totalChars <= _chunkCharSize) {
      final rows = await db.rawQuery(
          'SELECT "$col" AS val FROM hk_rules WHERE id = ? LIMIT 1', [id]);
      return rows.isNotEmpty ? rows.first['val']?.toString() : null;
    }

    final buffer = StringBuffer();
    var offset = 1; // SQLite substr 为 1-based 字符偏移
    while (offset <= totalChars) {
      final rows = await db.rawQuery(
        'SELECT substr("$col", ?, ?) AS chunk FROM hk_rules WHERE id = ? LIMIT 1',
        [offset, _chunkCharSize, id],
      );
      if (rows.isEmpty) break;
      final chunk = rows.first['chunk']?.toString() ?? '';
      if (chunk.isEmpty) break;
      buffer.write(chunk);
      offset += chunk.runes.length;
    }
    return buffer.toString();
  }

  static Future<Set<String>> _resolveRuleColumns(DatabaseExecutor db) async {
    final cached = DatabaseSchemaMigrator.cachedRuleColumns;
    if (cached != null && cached.isNotEmpty) return cached;
    final info = await db.rawQuery('PRAGMA table_info(hk_rules)');
    final cols =
        info.map((c) => c['name']?.toString()).whereType<String>().toSet();
    DatabaseSchemaMigrator.cachedRuleColumns = cols;
    return cols;
  }
}
