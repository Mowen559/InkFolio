import '../../domain/models/rule.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../database/app_database.dart';
import '../database/rule_authoring_dao.dart';
import '../database/rule_dao.dart';
import '../engine/sandbox/hiker_storage_bridge.dart';
import '../kernel/contribution_registry.dart';
import '../market/rule_import_service.dart';
import '../toolkits/builtin_toolkit_registry.dart';

/// 事务提交后再刷新内存、贡献和通知；没有页面引用。
class RuleAuthoringPersistence {
  static RuleAuthoringDao create(AppDatabase database) => RuleAuthoringDao(
      withDb: database.runWithDb,
      onRefresh: (HikerRule rule, Map<String, dynamic>? packageJson) async {
        RuleDao.clearMemoryRuleCache();
        await database.clearRuleCache(rule.id);
        await database.clearRuleCache(rule.title);
        if (packageJson != null) {
          final stored = await database.getVar(RuleAuthoringDao.packagesKey);
          if (stored != null) HikerStorageBridge.updateVarMemoryCache(RuleAuthoringDao.packagesKey, stored);
          ContributionRegistry.instance.registerDeepApp(
              BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(DeepAppPackage.fromJson(packageJson)));
        }
        RuleImportService.changeNotifier.notifyRuleChanged();
        database.notifyRuleAuthoringCommit();
      });
}
