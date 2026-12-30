import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/market_page.dart';
import '../../presentation/pages/rules/rule_import_dialog.dart';
import '../../presentation/pages/sync/appearance_settings_sheet.dart';
import '../../presentation/toolkits/data_bootstrap_wizard_page.dart';
import '../browser/browser_app_launcher.dart';
import '../database/app_database.dart';
import '../navigation/safe_navigator.dart';
import '../toolkits/dsl_detail_enrichment_service.dart';
import '../toolkits/dsl_toolkit_host_actions.dart';

/// 宿主页面导航与详情/弹窗跳转协调器（从 DslHostBridge 拆出保持单文件 <= 500 行）
class DslHostNavigationHelper {
  DslHostNavigationHelper._();

  static Future<bool> handleOpenHost(
    BuildContext context,
    String target, {
    Map<String, dynamic>? params,
    VoidCallback? onOpenRuleDrawer,
  }) async {
    if (!context.mounted) return false;
    if (target.startsWith('toolkit')) {
      return DslToolkitHostActions.handleTarget(context, target, params: params);
    }
    switch (target) {
      case 'hikerDetail':
        final srcId = '${params?['sourceId'] ?? ''}'.trim();
        final detailUrl = '${params?['detailUrl'] ?? ''}'.trim();
        if (srcId.isEmpty || detailUrl.isEmpty) return false;
        final rules = await AppDatabase.instance.getAllRules();
        final matched = rules.where((r) => r.id == srcId || r.title == srcId).toList();
        if (matched.isNotEmpty && context.mounted) {
          final rule = matched.first;
          final item = RuleItem(
            title: '${params?['title'] ?? rule.title}',
            img: '${params?['cover'] ?? ''}',
            url: detailUrl,
          );
          await SafeNavigator.pushUnique(
            context,
            MaterialPageRoute(
              settings: const RouteSettings(name: '/detail'),
              builder: (_) => DetailPage(rule: rule, item: item, targetUrl: detailUrl.split(';').first),
            ),
            dedupeKey: 'detail:${rule.id}:${detailUrl.split(';').first}',
          );
          return true;
        }
        return false;
      case 'ruleDrawer':
        onOpenRuleDrawer?.call();
        return true;
      case 'importDialog':
        RuleImportDialog.showImportDialog(context: context, onReloadRules: () async {});
        return true;
      case 'ruleManager':
        await SafeNavigator.pushNamedUnique(context, '/rules_manager');
        return true;
      case 'dataBootstrapWizard':
        await SafeNavigator.pushUnique(
          context,
          MaterialPageRoute(settings: const RouteSettings(name: '/data_bootstrap'), builder: (_) => const DataBootstrapWizardPage()),
          dedupeKey: '/data_bootstrap',
        );
        return true;
      case 'market':
        final cat = '${params?['category'] ?? ''}'.trim();
        await SafeNavigator.pushUnique(
          context,
          MaterialPageRoute(settings: const RouteSettings(name: '/market'), builder: (_) => MarketPage(initialCategory: cat.isEmpty ? null : cat)),
          dedupeKey: '/market:${cat.isEmpty ? 'all' : cat}',
        );
        return true;
      case 'search':
        await SafeNavigator.pushNamedUnique(context, '/search');
        return true;
      case 'favorites':
        await SafeNavigator.pushNamedUnique(context, '/favorites_history');
        return true;
      case 'sync':
        await SafeNavigator.pushNamedUnique(context, '/sync');
        return true;
      case 'downloads':
        await SafeNavigator.pushNamedUnique(context, '/downloads');
        return true;
      case 'batchDownload':
        DslDetailEnrichmentService.openBatchDownloadSheet(context, params ?? const {});
        return true;
      case 'hostSettings':
        await AppearanceSettingsSheet.show(context);
        return true;
      case 'desktop':
        Navigator.of(context).popUntil((r) => r.isFirst);
        return true;
      case 'openBrowser':
        final rawUrl = '${params?['url'] ?? ''}'.trim();
        if (!BrowserAppLauncher.isHttpUrl(rawUrl)) return false;
        return BrowserAppLauncher.openUrl(context, rawUrl);
      case 'pinToDesktop':
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已将当前微应用同步至规则列表，可在首页或规则管理快速打开')),
          );
        }
        return true;
    }
    return false;
  }
}
