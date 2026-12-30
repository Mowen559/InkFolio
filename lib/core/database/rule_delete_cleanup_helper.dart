import '../engine/isolate/isolate_assets_and_storage.dart';
import '../engine/isolate/isolate_warm_pool.dart';

/// 规则删除后的作用域状态与缓存清理辅助器
class RuleDeleteCleanupHelper {
  RuleDeleteCleanupHelper._();

  static Future<void> cleanupScopedState(
    String ruleTitle, {
    required Future<void> Function(String cleanTitle) clearDbVars,
  }) async {
    final title = ruleTitle.trim();
    if (title.isEmpty) return;
    try {
      await IsolateAssetsAndStorage.waitForPendingWrites(timeout: const Duration(milliseconds: 500));
    } catch (_) {}
    HikerIsolateWarmPool.instance.invalidateRule(title);
    await clearDbVars(title);
  }

  static Future<void> afterDeleteRows(
    List<Map<String, Object?>> rows, {
    Future<void> Function(String keyOrId)? clearRuleCache,
    Future<void> Function(String ruleTitle)? cleanupRuleScopedState,
  }) async {
    for (final row in rows) {
      final actualId = row['id']?.toString() ?? '';
      final title = row['title']?.toString() ?? '';
      if (clearRuleCache != null) {
        if (actualId.isNotEmpty) await clearRuleCache(actualId);
        if (title.isNotEmpty) await clearRuleCache(title);
      }
      if (title.isNotEmpty) await cleanupRuleScopedState?.call(title);
    }
  }
}
