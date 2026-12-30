import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';

/// 规则导入冲突处理动作
enum RuleImportConflictAction {
  renameAsNew,
  overwriteExisting,
  cancel,
}

/// 规则导入冲突描述（同标题冲突，或同 ID 不同标题冲突）
class RuleImportConflict {
  final HikerRule incoming;
  final HikerRule? existingByTitle;
  final HikerRule? existingById;
  final String suggestedTitle;

  const RuleImportConflict({
    required this.incoming,
    this.existingByTitle,
    this.existingById,
    required this.suggestedTitle,
  });

  bool get hasSameTitle => existingByTitle != null;
  bool get hasSameIdDifferentTitle =>
      existingById != null &&
      existingById!.title.trim() != incoming.title.trim();
  HikerRule? get primaryExisting => existingByTitle ?? existingById;
}

/// 规则导入冲突处理决策
class RuleImportConflictResolution {
  final RuleImportConflictAction action;
  final String? newTitle;

  const RuleImportConflictResolution({
    required this.action,
    this.newTitle,
  });

  const RuleImportConflictResolution.renameAsNew(String title)
      : action = RuleImportConflictAction.renameAsNew,
        newTitle = title;

  const RuleImportConflictResolution.overwriteExisting()
      : action = RuleImportConflictAction.overwriteExisting,
        newTitle = null;

  const RuleImportConflictResolution.cancel()
      : action = RuleImportConflictAction.cancel,
        newTitle = null;
}

typedef RuleImportConflictResolver = FutureOr<RuleImportConflictResolution?>
    Function(RuleImportConflict conflict);

/// 规则导入处理结果
class RuleImportResult {
  final bool success;
  final bool cancelled;
  final List<HikerRule> rules;
  final String message;
  final List<String> warnings;
  final String? targetPageUrl;

  RuleImportResult({
    required this.success,
    this.cancelled = false,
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
