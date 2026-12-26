import '../dsl/dsl_app_repository.dart';
import '../market/market_rule_item.dart';
import 'data_bootstrap_models.dart';

/// 订阅源 / 规则对解析底座组件的依赖描述
class ComponentDependencySpec {
  final String appId;
  final String displayName;
  final String role;

  const ComponentDependencySpec({
    required this.appId,
    required this.displayName,
    this.role = '',
  });
}

/// 五域初始化与一键导入共享的组件依赖映射与安装态探针（单一事实源）
class SubscriptionComponentDependency {
  SubscriptionComponentDependency._();

  static const ComponentDependencySpec tvboxHub = ComponentDependencySpec(
    appId: 'toolkit-tvbox-live-hub',
    displayName: 'TVBox 与直播解析组件',
    role: 'catalog-provider',
  );

  static const ComponentDependencySpec catvodHost = ComponentDependencySpec(
    appId: 'toolkit-catvod-host',
    displayName: 'CatVod 猫源解析组件',
    role: 'searchable-source',
  );

  static const ComponentDependencySpec pythonSpider = ComponentDependencySpec(
    appId: 'toolkit-python-spider',
    displayName: 'Python 爬虫运行组件',
    role: 'searchable-source',
  );

  static ComponentDependencySpec? forDomain(BootstrapDomain domain) => switch (domain) {
        BootstrapDomain.tvbox => tvboxHub,
        BootstrapDomain.catvod => catvodHost,
        BootstrapDomain.python => pythonSpider,
        BootstrapDomain.runtimeEnv => null,
        BootstrapDomain.hiker => null,
      };

  static ComponentDependencySpec? forMarketItem(MarketRuleItem item) {
    if (item.isCapabilityBase) return null;
    final blob = [
      item.id,
      item.rawCategory,
      item.category,
      ...item.protocols,
    ].join(' ').toLowerCase();

    if (blob.contains('catvod') || blob.contains('猫源')) return catvodHost;
    if (blob.contains('tvbox_py') || blob.contains('python')) return pythonSpider;
    if (blob.contains('tvbox') || blob.contains('live_playlist')) return tvboxHub;
    return null;
  }

  static Future<bool> isInstalled(
    String appId, {
    Future<bool> Function(String appId)? checkerOverride,
  }) async {
    if (checkerOverride != null) return checkerOverride(appId);
    try {
      return (await DslAppRepository.resolveAppById(appId)) != null;
    } catch (_) {
      return false;
    }
  }

  static MarketRuleItem? findMarketBaseItem(
    ComponentDependencySpec spec,
    List<MarketRuleItem> allMarketRules,
  ) {
    final caps = allMarketRules.where((r) => r.isCapabilityBase).toList();
    for (final r in caps) {
      if (r.id == spec.appId || r.id.contains(spec.appId)) return r;
    }
    for (final r in caps) {
      if (r.replaces.any((rep) => rep == spec.appId || rep.endsWith(':${spec.appId}'))) return r;
    }
    for (final r in caps) {
      final hay = '${r.id} ${r.title} ${r.description}'.toLowerCase();
      if (spec.appId == tvboxHub.appId && (hay.contains('tvbox') || hay.contains('直播'))) return r;
      if (spec.appId == catvodHost.appId && (hay.contains('catvod') || hay.contains('猫源'))) return r;
      if (spec.appId == pythonSpider.appId && hay.contains('python')) return r;
    }
    return null;
  }
}
