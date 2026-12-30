import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import 'rule_import_service.dart';

/// 规则复制 / 另存为新规则服务。
///
/// 方案约定：
/// - 修改已有规则标题：仅重命名，保留原 ID；
/// - 另存为新规则：按新标题重新生成 ID（若稳定哈希 ID 被历史规则占用则自动追加 `_2`、`_3`），
///   原规则内容与 ID 保持不变。
class RuleCopyService {
  RuleCopyService._();

  static Future<String> suggestCopyTitle(String sourceTitle) async {
    final base = sourceTitle.trim().isEmpty ? '未命名规则' : sourceTitle.trim();
    for (var i = 1; i <= 200; i++) {
      final candidate = i == 1 ? '$base (副本)' : '$base (副本 $i)';
      final owner = await AppDatabase.instance.getRuleByTitle(candidate);
      if (owner == null) return candidate;
    }
    return '$base (副本 ${DateTime.now().millisecondsSinceEpoch})';
  }

  /// 构建副本（不落库）：按新标题生成新 ID，并同步 sourceJson 内 title/id。
  static Future<HikerRule> buildCopy({
    required HikerRule source,
    required String newTitle,
  }) async {
    final title = newTitle.trim();
    final error = await RuleImportService.validateNewRuleTitle(title);
    if (error != null) {
      throw StateError(error);
    }
    return RuleImportService.rekeyRuleForNewTitle(source, title);
  }

  /// 持久化已通过校验与重签 ID 的副本，避免重复校验与重复 rekey
  static Future<HikerRule> savePreparedCopy(HikerRule preparedCopy) async {
    await AppDatabase.instance.insertOrUpdateRule(preparedCopy);
    HikerIsolateWarmPool.instance.invalidateRule(preparedCopy.title);
    RuleImportService.changeNotifier.notifyRuleChanged();
    return preparedCopy;
  }

  /// 构建并持久化副本；原规则行保持不变。
  static Future<HikerRule> saveAsNewCopy({
    required HikerRule source,
    required String newTitle,
  }) async {
    final copy = await buildCopy(source: source, newTitle: newTitle);
    return savePreparedCopy(copy);
  }
}
