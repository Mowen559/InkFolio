import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_checkpoint_store.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_coordinator.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_domain_executor.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_models.dart';
import 'package:deepcloud_mobile/core/bootstrap/subscription_component_dependency.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_dependency_guard.dart';
import 'package:deepcloud_mobile/presentation/toolkits/data_bootstrap_wizard_page.dart';

void main() {
  test('SubscriptionComponentDependency resolves domain and market item dependencies', () {
    expect(SubscriptionComponentDependency.forDomain(BootstrapDomain.tvbox)?.appId, 'toolkit-tvbox-live-hub');
    expect(SubscriptionComponentDependency.forDomain(BootstrapDomain.catvod)?.appId, 'toolkit-catvod-host');
    expect(SubscriptionComponentDependency.forDomain(BootstrapDomain.python)?.appId, 'toolkit-python-spider');
    expect(SubscriptionComponentDependency.forDomain(BootstrapDomain.runtimeEnv), isNull);
    expect(SubscriptionComponentDependency.forDomain(BootstrapDomain.hiker), isNull);

    const tvRule = MarketRuleItem(
      id: 'sub_tvbox_demo',
      title: 'TVBox 聚合',
      author: 'test',
      version: '1',
      category: 'TVBox',
      rawCategory: 'tvbox',
      description: 'demo',
      icon: '',
      ruleUrl: 'https://example.invalid/tv.json',
    );
    const baseItem = MarketRuleItem(
      id: 'toolkit-tvbox-live-hub',
      title: 'TVBox 与直播服务',
      author: 'test',
      version: '1',
      category: '能力底座',
      rawCategory: 'capability',
      description: 'base',
      icon: '',
      ruleUrl: 'https://example.invalid/base.json',
      capabilityBase: true,
    );

    final dep = SubscriptionComponentDependency.forMarketItem(tvRule);
    expect(dep?.appId, 'toolkit-tvbox-live-hub');
    expect(SubscriptionComponentDependency.forMarketItem(baseItem), isNull);
    expect(SubscriptionComponentDependency.findMarketBaseItem(dep!, [tvRule, baseItem])?.id, 'toolkit-tvbox-live-hub');
  });

  testWidgets('DataBootstrapWizardPage warns on missing TVBox component and redirects to capability step', (tester) async {
    final mem = <String, String>{};
    var executed = 0;
    final coord = DataBootstrapCoordinator(
      checkpointStore: BootstrapCheckpointStore(readVar: (k) async => mem[k], writeVar: (k, v) async => mem[k] = v),
      executor: DataBootstrapDomainExecutor(
        installOverride: (item, _) async {
          executed++;
          return BootstrapArtifact(domain: item.domain, packId: 'p_${item.id}');
        },
        uninstallOverride: (_) async {},
      ),
    );
    const bundle = BootstrapCatalogBundle(
      repoUrl: 'https://example.invalid/rules-index.json',
      bootstrapRootUrl: 'https://example.invalid/bootstrap/',
      title: '初始化清单',
      sections: [
        BootstrapSectionMeta(domain: BootstrapDomain.runtimeEnv, title: '运行环境与依赖', manifestPath: 'r.json', order: 1),
        BootstrapSectionMeta(domain: BootstrapDomain.tvbox, title: 'TVBox 订阅源', manifestPath: 't.json', order: 2),
      ],
      itemsByDomain: {
        BootstrapDomain.runtimeEnv: [],
        BootstrapDomain.tvbox: [
          BootstrapCatalogItem(id: 'tv1', domain: BootstrapDomain.tvbox, title: '精选 TVBox', recommended: true),
        ],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DataBootstrapWizardPage(
          initialDomain: BootstrapDomain.tvbox,
          coordinatorOverride: coord,
          catalogLoaderOverride: () async => bundle,
          dependencyCheckerOverride: (_) async => false,
          capabilityLoaderOverride: ({forceRefresh = false}) async => const [],
          capabilityInstalledLoaderOverride: () async => const {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('缺少依赖组件：TVBox 与直播解析组件'), findsOneWidget);
    expect(find.text('初始化向导'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();
    expect(executed, 0);
    expect(find.text('规则仓库能力底座'), findsWidgets);
  });

  testWidgets('MarketDependencyGuard prompts and installs missing base before proceeding', (tester) async {
    var baseInstalled = false;
    var okResult = false;
    const tvRule = MarketRuleItem(
      id: 'sub_tvbox_demo',
      title: 'TVBox 订阅',
      author: 'test',
      version: '1',
      category: 'TVBox',
      rawCategory: 'tvbox',
      description: 'demo',
      icon: '',
      ruleUrl: 'https://example.invalid/tv.json',
    );
    const baseItem = MarketRuleItem(
      id: 'toolkit-tvbox-live-hub',
      title: 'TVBox 与直播服务',
      author: 'test',
      version: '1',
      category: '能力底座',
      rawCategory: 'capability',
      description: 'base',
      icon: '',
      ruleUrl: 'https://example.invalid/base.json',
      capabilityBase: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                okResult = await MarketDependencyGuard.ensureInstalled(
                  ctx,
                  item: tvRule,
                  allMarketRules: const [tvRule, baseItem],
                  checkerOverride: (_) async => baseInstalled,
                  onInstallDependency: (_) async => baseInstalled = true,
                );
              },
              child: const Text('一键导入测试'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('一键导入测试'));
    await tester.pumpAndSettle();
    expect(find.text('缺少依赖组件'), findsOneWidget);
    await tester.tap(find.text('先装依赖并导入'));
    await tester.pumpAndSettle();
    expect(baseInstalled, isTrue);
    expect(okResult, isTrue);
  });

  test('findMarketBaseItem prioritizes explicit replaces over fuzzy description match', () {
    const coreItem = MarketRuleItem(
      id: 'tool:toolkit-core-runtime',
      title: '核心运行底座',
      author: 'test',
      version: '1',
      category: '能力底座',
      rawCategory: 'capability',
      description: '统一运行底座',
      icon: '',
      ruleUrl: 'https://example.invalid/core.json',
      capabilityBase: true,
      replaces: ['toolkit-tvbox-live-hub'],
    );
    const fuzzyItem = MarketRuleItem(
      id: 'tool:toolkit-other',
      title: '其他工具',
      author: 'test',
      version: '1',
      category: '能力底座',
      rawCategory: 'capability',
      description: '含 tvbox 关键词',
      icon: '',
      ruleUrl: 'https://example.invalid/other.json',
      capabilityBase: true,
    );
    expect(
      SubscriptionComponentDependency.findMarketBaseItem(
        SubscriptionComponentDependency.tvboxHub,
        const [fuzzyItem, coreItem],
      )?.id,
      'tool:toolkit-core-runtime',
    );
  });

  testWidgets('MarketDependencyGuard shows feedback when dependency stays missing or fails', (tester) async {
    const tvRule = MarketRuleItem(
      id: 'sub_tvbox_demo',
      title: 'TVBox 订阅',
      author: 'test',
      version: '1',
      category: 'TVBox',
      rawCategory: 'tvbox',
      description: 'demo',
      icon: '',
      ruleUrl: 'https://example.invalid/tv.json',
    );
    const baseItem = MarketRuleItem(
      id: 'toolkit-tvbox-live-hub',
      title: 'TVBox 与直播服务',
      author: 'test',
      version: '1',
      category: '能力底座',
      rawCategory: 'capability',
      description: 'base',
      icon: '',
      ruleUrl: 'https://example.invalid/base.json',
      capabilityBase: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => MarketDependencyGuard.ensureInstalled(
                ctx,
                item: tvRule,
                allMarketRules: const [tvRule, baseItem],
                checkerOverride: (_) async => false,
                onInstallDependency: (_) async {},
              ),
              child: const Text('触发校验'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('触发校验'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('先装依赖并导入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('仍未检测到 toolkit-tvbox-live-hub'), findsOneWidget);
  });
}
