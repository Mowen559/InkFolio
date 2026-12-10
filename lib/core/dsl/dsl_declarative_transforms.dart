import 'dart:convert';
import 'dsl_expression_and_extractors.dart';

/// Pure declarative zero-JS data transforms for DSL v3 (safe across Windows/Android).
class DslDeclarativeTransforms {
  DslDeclarativeTransforms._();

  static const int maxItems = 10000;
  static const int maxBytes = 1024 * 1024;
  static const Set<String> ops = {'filter', 'sort', 'mapFields', 'slice', 'dedup', 'merge'};
  static const Set<String> _protoKeys = {'__proto__', 'constructor', 'prototype'};

  static bool isTransformOp(String op) => ops.contains(op);

  static dynamic _safeReadField(dynamic item, String rawPath) {
    final segments = rawPath.trim().replaceAllMapped(RegExp(r'\[(\d+)\]'), (m) => '.${m.group(1)}').split('.').where((s) => s.isNotEmpty);
    if (segments.any(_protoKeys.contains)) throw StateError('FORBIDDEN_PROTO_KEY: $rawPath');
    return DslExpressionAndExtractors.readPath(item, rawPath);
  }

  static void _assertBudget(dynamic value) {
    if (value is List && value.length > maxItems) {
      throw StateError('CONTRACT_BUDGET_EXCEEDED: items>$maxItems');
    }
    final encoded = utf8.encode(jsonEncode(value));
    if (encoded.length > maxBytes) {
      throw StateError('CONTRACT_BUDGET_EXCEEDED: bytes>$maxBytes');
    }
  }

  static bool _matchesClause(dynamic item, dynamic where, [int depth = 0]) {
    if (where is! Map || depth > 2) throw StateError('INVALID_FILTER_WHERE');
    if (where['all'] is List) return (where['all'] as List).every((c) => _matchesClause(item, c, depth + 1));
    if (where['any'] is List) return (where['any'] as List).any((c) => _matchesClause(item, c, depth + 1));
    final field = where['field']?.toString() ?? '';
    final cmp = where['cmp']?.toString() ?? '';
    final target = where['value'];
    final val = _safeReadField(item, field);
    switch (cmp) {
      case 'eq':
        return val == target;
      case 'neq':
        return val != target;
      case 'gt':
        return (_toNum(val) ?? double.nan) > (_toNum(target) ?? double.nan);
      case 'gte':
        return (_toNum(val) ?? double.nan) >= (_toNum(target) ?? double.nan);
      case 'lt':
        return (_toNum(val) ?? double.nan) < (_toNum(target) ?? double.nan);
      case 'lte':
        return (_toNum(val) ?? double.nan) <= (_toNum(target) ?? double.nan);
      case 'contains':
        return val is List ? val.contains(target) : '${val ?? ''}'.contains('${target ?? ''}');
      case 'in':
        return target is List && target.contains(val);
      case 'notEmpty':
        return val != null && '$val'.isNotEmpty && (val is! List || val.isNotEmpty);
      default:
        throw StateError('INVALID_FILTER_CMP: $cmp');
    }
  }

  static num? _toNum(dynamic v) => v is num ? v : num.tryParse('${v ?? ''}');

  static dynamic runStep(dynamic currentData, Map<String, dynamic> step, Map<String, dynamic> stepCtx) {
    final op = step['op']?.toString() ?? '';
    final source = step.containsKey('input') && step['input'] != null ? step['input'] : currentData;
    switch (op) {
      case 'filter':
        final list = source is List ? source : const [];
        _assertBudget(list);
        final out = list.where((it) => _matchesClause(it, step['where'])).toList();
        _assertBudget(out);
        return out;
      case 'sort':
        final list = source is List ? List<dynamic>.from(source) : <dynamic>[];
        _assertBudget(list);
        final by = step['by']?.toString() ?? '';
        final desc = step['order']?.toString() == 'desc';
        final numeric = step['numeric'] == true;
        final decorated = [for (var i = 0; i < list.length; i++) (item: list[i], idx: i, key: _safeReadField(list[i], by))];
        decorated.sort((a, b) {
          if (a.key == null && b.key == null) return a.idx.compareTo(b.idx);
          if (a.key == null) return 1;
          if (b.key == null) return -1;
          int cmp;
          if (numeric) {
            cmp = (_toNum(a.key) ?? 0).compareTo(_toNum(b.key) ?? 0);
          } else if (a.key is num && b.key is num) {
            cmp = (a.key as num).compareTo(b.key as num);
          } else {
            cmp = '${a.key}'.compareTo('${b.key}');
          }
          if (cmp == 0) return a.idx.compareTo(b.idx);
          return desc ? -cmp : cmp;
        });
        return [for (final d in decorated) d.item];
      case 'mapFields':
        final fieldsRaw = step['fields'] is Map ? Map<String, dynamic>.from(step['fields'] as Map) : const <String, dynamic>{};
        for (final entry in fieldsRaw.entries) {
          if (_protoKeys.contains(entry.key)) throw StateError('FORBIDDEN_PROTO_KEY: ${entry.key}');
          final vStr = entry.value?.toString() ?? '';
          if (RegExp(r'(?:__proto__|constructor|prototype)').hasMatch(vStr)) throw StateError('FORBIDDEN_PROTO_KEY: $vStr');
        }
        Map<String, dynamic> mapOne(dynamic item, int index) {
          final itemMap = item is Map ? Map<String, dynamic>.from(item) : {'value': item};
          final rowCtx = {...stepCtx, 'item': itemMap, 'index': index};
          final out = <String, dynamic>{};
          for (final entry in fieldsRaw.entries) {
            final expr = entry.value;
            if (expr is String && !expr.contains(r'${') && !expr.contains('|') && !expr.contains('||')) {
              out[entry.key] = _safeReadField(itemMap, expr);
            } else {
              out[entry.key] = DslExpressionAndExtractors.evaluate(expr, rowCtx);
            }
          }
          return out;
        }
        if (source is List) {
          _assertBudget(source);
          final out = [for (var i = 0; i < source.length; i++) mapOne(source[i], i)];
          _assertBudget(out);
          return out;
        }
        if (source is Map) {
          final out = mapOne(source, 0);
          _assertBudget(out);
          return out;
        }
        return source;
      case 'slice':
        final list = source is List ? source : const [];
        _assertBudget(list);
        final offset = ((step['offset'] is num ? (step['offset'] as num).toInt() : int.tryParse('${step['offset'] ?? 0}') ?? 0)).clamp(0, list.length);
        final limit = ((step['limit'] is num ? (step['limit'] as num).toInt() : int.tryParse('${step['limit'] ?? list.length}') ?? list.length)).clamp(0, list.length);
        final end = (offset + limit).clamp(offset, list.length);
        return list.sublist(offset, end);
      case 'dedup':
        final list = source is List ? source : const [];
        _assertBudget(list);
        final by = step['by']?.toString() ?? '';
        final keepLast = step['keep']?.toString() == 'last';
        final seen = <String, dynamic>{};
        final order = <String>[];
        for (final item in list) {
          final kv = _safeReadField(item, by);
          final k = kv == null ? '__null__' : '${kv.runtimeType}:$kv';
          if (!seen.containsKey(k)) {
            order.add(k);
            seen[k] = item;
          } else if (keepLast) {
            seen[k] = item;
          }
        }
        return [for (final k in order) seen[k]];
      case 'merge':
        final inputs = step['inputs'] is List ? step['inputs'] as List : const [];
        if (step['mode']?.toString() == 'objectMerge') {
          final merged = <String, dynamic>{};
          for (final src in inputs) {
            if (src is Map) {
              for (final e in src.entries) {
                if (_protoKeys.contains('${e.key}')) throw StateError('FORBIDDEN_PROTO_KEY: ${e.key}');
                merged['${e.key}'] = e.value;
              }
            }
          }
          _assertBudget(merged);
          return merged;
        }
        final concat = <dynamic>[];
        for (final src in inputs) {
          if (src is List) {
            concat.addAll(src);
          } else if (src != null) {
            concat.add(src);
          }
          if (concat.length > maxItems) throw StateError('CONTRACT_BUDGET_EXCEEDED: items>$maxItems');
        }
        _assertBudget(concat);
        return concat;
      default:
        throw StateError('UNKNOWN_PIPELINE_OP: $op');
    }
  }
}
