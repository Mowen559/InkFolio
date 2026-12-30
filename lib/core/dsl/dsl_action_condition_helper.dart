import 'dsl_expression_and_extractors.dart';
import 'dsl_unified_expr_engine.dart';

/// 动作与管道统一条件求值器（支持 all/any/not/eq/neq/gt/gte/lt/lte/startsWith/endsWith/in/contains/regex/notEmpty/empty）
class DslActionConditionHelper {
  DslActionConditionHelper._();

  static bool matches(dynamic rawWhen, Map<String, dynamic> scope) {
    return DslUnifiedExprEngine.matchesUnifiedCondition(
      rawWhen,
      scope,
      DslExpressionAndExtractors.evaluate,
    );
  }
}
