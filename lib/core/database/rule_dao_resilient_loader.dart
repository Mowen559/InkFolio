import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import 'database_schema_migrator.dart';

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
  static Future<({List<HikerRule> rules, int skippedCount})> loadRowByRowWithChunkFallback(
    Database db, {
    required Future<HikerRule?> Function(String id) readWholeRowById,
    required Future<HikerRule> Function(Database db, HikerRule rule) normalizeAndCache,
  }) async {
    final idRows = await db.query('hk_rules', columns: ['id'], orderBy: 'create_time DESC');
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
          rule = await loadSingleRuleChunked(db, id, availableCols: availableCols);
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

  /// 仅加载轻元数据列（排除 find_rule/pages/source_json 等大字段），用于列表展示与查重
  static Future<List<HikerRule>> loadAllRuleMetadata(Database db) async {
    final availableCols = await _resolveRuleColumns(db);
    final selectLight = _lightColumns.where(availableCols.contains).toList();
    if (selectLight.isEmpty) return const [];
    try {
      final rows = await db.query(
        'hk_rules',
        columns: selectLight,
        orderBy: availableCols.contains('create_time') ? 'create_time DESC' : null,
      );
      return rows.map(HikerRule.fromMap).where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty).toList();
    } catch (e) {
      if (!isCursorWindowOrTooBigError(e)) rethrow;
      // 保留正常长度的 icon/url，仅跳过导致单行 CursorWindow 溢出的超长内联 Base64 字段
      final safeSelect = selectLight.map((c) {
        if (c == 'icon') return "CASE WHEN length(\"icon\") <= 16384 THEN \"icon\" ELSE '' END AS icon";
        if (c == 'url') return "CASE WHEN length(\"url\") <= 16384 THEN \"url\" ELSE '' END AS url";
        return '"$c"';
      }).join(', ');
      final orderClause = availableCols.contains('create_time') ? ' ORDER BY create_time DESC' : '';
      final rows = await db.rawQuery('SELECT $safeSelect FROM hk_rules$orderClause');
      return rows.map(HikerRule.fromMap).where((r) => r.title.trim().isNotEmpty || r.id.trim().isNotEmpty).toList();
    }
  }

  /// 绕开单行 2MB CursorWindow 限制：先读轻列，再对超长大字段按 Unicode 字符分片拼接
  static Future<HikerRule?> loadSingleRuleChunked(
    Database db,
    String id, {
    Set<String>? availableCols,
  }) async {
    final cols = availableCols ?? await _resolveRuleColumns(db);
    final selectLight = _lightColumns.where(cols.contains).toList();
    if (selectLight.isEmpty) return null;

    final baseRows = await db.query('hk_rules', columns: selectLight, where: 'id = ?', whereArgs: [id], limit: 1);
    if (baseRows.isEmpty) return null;

    final merged = Map<String, dynamic>.from(baseRows.first);
    for (final col in _heavyColumns) {
      if (!cols.contains(col)) continue;
      merged[col] = await _readTextColumnChunked(db, id, col);
    }
    return HikerRule.fromMap(merged);
  }

  static Future<String?> _readTextColumnChunked(Database db, String id, String col) async {
    final lenRows = await db.rawQuery('SELECT length("$col") AS len FROM hk_rules WHERE id = ? LIMIT 1', [id]);
    if (lenRows.isEmpty) return null;
    final rawLen = lenRows.first['len'];
    if (rawLen == null) return null;
    final totalChars = (rawLen as num).toInt();
    if (totalChars <= 0) return '';

    if (totalChars <= _chunkCharSize) {
      final rows = await db.rawQuery('SELECT "$col" AS val FROM hk_rules WHERE id = ? LIMIT 1', [id]);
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

  static Future<Set<String>> _resolveRuleColumns(Database db) async {
    final cached = DatabaseSchemaMigrator.cachedRuleColumns;
    if (cached != null && cached.isNotEmpty) return cached;
    final info = await db.rawQuery('PRAGMA table_info(hk_rules)');
    final cols = info.map((c) => c['name']?.toString()).whereType<String>().toSet();
    DatabaseSchemaMigrator.cachedRuleColumns = cols;
    return cols;
  }
}
