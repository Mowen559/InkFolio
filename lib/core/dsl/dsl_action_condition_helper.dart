import 'dsl_expression_and_extractors.dart';

/// 动作级条件分流求值器（对应 DSL `when` 守卫）
///
/// 支持三种形态：
/// - `bool`: 直接判定
/// - `String`: 求值模板后非空且非 `"false"` / `"0"` 即为真
/// - `Map`: `{ value, eq?, neq?, contains?, regex?, notEmpty?, empty?, all? }`
class DslActionConditionHelper {
  DslActionConditionHelper._();

  static bool matches(dynamic rawWhen, Map<String, dynamic> scope) {
    if (rawWhen == null) return true;
    if (rawWhen is bool) return rawWhen;
    if (rawWhen is String) {
      final evaluated = DslExpressionAndExtractors.evaluate(rawWhen, scope);
      return _isTruthy(evaluated);
    }
    if (rawWhen is Map) {
      final rawAll = rawWhen['all'];
      if (rawAll is List) {
        return rawAll.every((item) => matches(item, scope));
      }
      final evaluated = DslExpressionAndExtractors.evaluate(rawWhen, scope);
      if (evaluated is! Map) return false;
      final val = evaluated['value'];
      final strVal = val == null ? '' : val.toString();

      if (evaluated.containsKey('eq') && strVal != '${evaluated['eq'] ?? ''}') {
        return false;
      }
      if (evaluated.containsKey('neq') && strVal == '${evaluated['neq'] ?? ''}') {
        return false;
      }
      if (evaluated.containsKey('contains')) {
        final needle = '${evaluated['contains'] ?? ''}';
        if (needle.isEmpty || !strVal.contains(needle)) return false;
      }
      if (evaluated.containsKey('regex')) {
        final pattern = '${evaluated['regex'] ?? ''}';
        if (pattern.isEmpty) return false;
        try {
          if (!RegExp(pattern, caseSensitive: false).hasMatch(strVal)) return false;
        } catch (_) {
          return false;
        }
      }
      if (evaluated['notEmpty'] == true && !_isNonEmpty(val)) {
        return false;
      }
      if (evaluated['empty'] == true && _isNonEmpty(val)) {
        return false;
      }
      return true;
    }
    return true;
  }

  static bool _isTruthy(dynamic val) {
    if (val == null) return false;
    if (val is bool) return val;
    if (val is num) return val != 0;
    if (val is List) return val.isNotEmpty;
    if (val is Map) return val.isNotEmpty;
    final s = val.toString().trim().toLowerCase();
    return s.isNotEmpty && s != 'false' && s != '0' && s != 'null';
  }

  static bool _isNonEmpty(dynamic val) {
    if (val == null) return false;
    if (val is List) return val.isNotEmpty;
    if (val is Map) return val.isNotEmpty;
    return val.toString().trim().isNotEmpty;
  }
}
