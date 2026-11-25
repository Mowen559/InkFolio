import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';

/// 规则导入处理结果
class RuleImportResult {
  final bool success;
  final List<HikerRule> rules;
  final String message;

  RuleImportResult({
    required this.success,
    this.rules = const [],
    required this.message,
  });
}

/// 全局规则更新响应式总线派生类
class RuleChangeNotifier extends ChangeNotifier {
  void notifyRuleChanged() => notifyListeners();
}
