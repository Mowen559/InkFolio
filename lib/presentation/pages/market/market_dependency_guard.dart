import 'package:flutter/material.dart';
import '../../../core/bootstrap/subscription_component_dependency.dart';
import '../../../core/market/market_rule_item.dart';

/// 插件市场「一键导入」依赖组件前置校验与自动补装弹窗守卫
class MarketDependencyGuard {
  MarketDependencyGuard._();

  static Future<bool> ensureInstalled(
    BuildContext context, {
    required MarketRuleItem item,
    required List<MarketRuleItem> allMarketRules,
    required Future<void> Function(MarketRuleItem depItem) onInstallDependency,
    Future<bool> Function(String appId)? checkerOverride,
  }) async {
    final dep = SubscriptionComponentDependency.forMarketItem(item);
    if (dep == null) return true;
    final installed = await SubscriptionComponentDependency.isInstalled(
      dep.appId,
      checkerOverride: checkerOverride,
    );
    if (installed) return true;
    if (!context.mounted) return false;

    final depItem = SubscriptionComponentDependency.findMarketBaseItem(dep, allMarketRules);
    final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('缺少依赖组件'),
            content: Text(
              depItem != null
                  ? '「${item.title}」需要依赖组件「${dep.displayName}」(${dep.appId}) 才能解析导入。\n\n是否先一键安装该依赖组件，再继续导入？'
                  : '「${item.title}」需要依赖组件「${dep.displayName}」(${dep.appId})。\n\n当前规则仓库未找到该底座，请先在「能力底座」分类下安装后再重试。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(depItem != null ? '取消' : '知道了'),
              ),
              if (depItem != null)
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('先装依赖并导入'),
                ),
            ],
          ),
        ) ??
        false;

    if (!proceed || depItem == null) return false;
    try {
      await onInstallDependency(depItem);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('依赖组件「${depItem.title}」安装失败：$e')),
        );
      }
      return false;
    }
    final ready = await SubscriptionComponentDependency.isInstalled(
      dep.appId,
      checkerOverride: checkerOverride,
    );
    if (!ready && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('依赖组件安装后仍未检测到 ${dep.appId}，请刷新或前往「能力底座」确认')),
      );
    }
    return ready;
  }
}
