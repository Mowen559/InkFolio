import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';

/// 规则导入处理结果
class RuleImportResult {
  final bool success;
  final List<HikerRule> rules;
  final String message;
  final List<String> warnings;
  final String? targetPageUrl;

  RuleImportResult({
    required this.success,
    this.rules = const [],
    required this.message,
    this.warnings = const [],
    this.targetPageUrl,
  });
}

/// 全局规则更新与显式打开请求响应式总线
class RuleChangeNotifier extends ChangeNotifier {
  HikerRule? _pendingOpenRule;

  /// 通知规则列表或配置已变更（不触发自动打开/跳转）
  void notifyRuleChanged() => notifyListeners();

  /// 用户显式确认“立即打开”某小程序时派发一次性唤醒请求
  void requestOpenRule(HikerRule rule) {
    _pendingOpenRule = rule;
    notifyListeners();
  }

  /// 消费并清空待打开的小程序请求
  HikerRule? consumePendingOpenRule() {
    final target = _pendingOpenRule;
    _pendingOpenRule = null;
    return target;
  }
}
