import 'dart:convert';
import 'dsl_unified_expr_engine.dart';

class DslStateHelpers {
  static List<dynamic> mergeUniqueRecords(dynamic existing, List<dynamic> incoming) {
    final base = existing is List ? List<dynamic>.from(existing) : <dynamic>[];
    String keyOf(dynamic it) => it is Map ? '${it['id'] ?? it['url'] ?? it['title'] ?? jsonEncode(it)}' : '$it';
    final seen = base.map(keyOf).toSet();
    for (final item in incoming) {
      if (seen.add(keyOf(item))) base.add(item);
    }
    return base;
  }

  static Map<String, dynamic> writeStatePath(
    Map<String, dynamic> prev,
    String rawAssignTo,
    dynamic value,
  ) {
    final clean = rawAssignTo.replaceFirst(RegExp(r'^state\.'), '');
    final parts = clean.split('.').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty || parts.any(DslUnifiedExprEngine.isForbiddenProtoKey)) return prev;
    final next = Map<String, dynamic>.from(prev);
    Map<String, dynamic> cur = next;
    for (var i = 0; i < parts.length - 1; i++) {
      final k = parts[i];
      cur[k] = cur[k] is Map ? Map<String, dynamic>.from(cur[k]) : <String, dynamic>{};
      cur = cur[k] as Map<String, dynamic>;
    }
    cur[parts.last] = value;
    return next;
  }

}
