import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/market_index_cache.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/user_rule_repo_bootstrap_service.dart';
import 'package:deepcloud_mobile/domain/models/rule_source.dart';
import 'package:deepcloud_mobile/presentation/components/post_update_changelog_gate.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_feature_guide_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('退出登录与切换离线模式会清理云端 bound_* 仓库并保留自定义源', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseSchemaMigrator.createDB(db, 9);
    await DatabaseSchemaMigrator.onOpen(db);
    AppDatabase.instance.setDatabaseForTesting(db);
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    const cloudUrl = 'https://cdn.example.com/official/rules-index.json';
    await UserRuleRepoBootstrapService.instance.bindUnifiedSourceLocally(
      const UserRuleRepoBinding(
        bound: true,
        repoUrl: cloudUrl,
        repoName: '墨海官方规则库',
        onboardingCompleted: true,
      ),
    );
    await MarketIndexCache.writeSnapshot(
      cloudUrl,
      rawBody: '{"rules":[]}',
    );
    expect((await MarketService.instance.getSubscriptionUrl()), cloudUrl);

    // 额外添加一个用户手工自建仓库
    await AppDatabase.instance.addRuleSource(
      const RuleSource(
        id: 'custom_local_1',
        name: '我的自建源',
        url: 'https://my.local/rules.json',
        isActive: false,
        createdAt: 100,
      ),
    );

    await CloudAuthService.instance.enterOfflineGuestMode();

    final sources = await AppDatabase.instance.getRuleSources();
    expect(sources.any((s) => s.id.startsWith('bound_')), isFalse);
    expect(sources.map((s) => s.id), ['custom_local_1']);
    expect(await AppDatabase.instance.getVar('bound_rule_repo_url'), isNull);
    expect(await AppDatabase.instance.getVar('market_custom_subscription_url'), isNull);
    expect(await MarketIndexCache.readSnapshot(cloudUrl), isNull);
  });

  testWidgets('更新日志关闭后顺序衔接五域初始化与新手功能引导中心', (tester) async {
    AppSettings.debugVarWriterOverride = (_, __) async {};
    addTearDown(() => AppSettings.debugVarWriterOverride = null);
    await AppSettings.instance.setUserAgreementStateForTest(
      version: AppSettings.currentUserAgreementVersion,
      acceptedAt: '2026-12-19T00:00:00',
      lastSeenVersion: '',
      featureGuideVersion: '',
      persist: false,
    );

    final navKey = GlobalKey<NavigatorState>();
    final events = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        builder: (context, child) => PostUpdateChangelogGate(
          navigatorKey: navKey,
          enableInTests: true,
          versionLoader: () async => 'v1.1.0+test',
          markdownLoader: () async => '## 2026-12-19\n- 测试更新日志条目\n',
          child: child ?? const SizedBox.shrink(),
        ),
        home: _ColdStartHomeStub(
          onRun: (ctx) => HomeFeatureGuideHelper.runColdStartSequence(
            ctx,
            HomeGuideActions(
              onReloadRules: () async {},
              onSwitchRule: (_) {},
              currentRule: () => null,
              hasRules: () => false,
              isSidebarOpen: () => false,
              openSidebar: () {},
              closeSidebar: () {},
            ),
            marketOnboardingOverride: (_) async => events.add('market'),
            repoUrlResolverOverride: () async {
              events.add('repo_resolved');
              return 'https://cdn.example.com/rules-index.json';
            },
            bootstrapWizardOpenerOverride: (_) async => events.add('bootstrap_wizard'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    // 顶层正在展示更新日志弹窗，新手引导尚未提前弹出
    expect(find.textContaining('v1.1.0+test'), findsOneWidget);
    expect(events, isEmpty);
    expect(find.text('墨海云笈 · 新手功能引导'), findsNothing);

    // 关闭更新日志弹窗后应依次串行触发五域初始化与新手引导中心
    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(events, ['market', 'repo_resolved', 'bootstrap_wizard']);
    expect(find.text('墨海云笈 · 新手功能引导'), findsOneWidget);
    expect(find.byKey(const ValueKey('guide_hub_bootstrap_btn')), findsOneWidget);
  });
}

class _ColdStartHomeStub extends StatefulWidget {
  final Future<void> Function(BuildContext ctx) onRun;
  const _ColdStartHomeStub({required this.onRun});

  @override
  State<_ColdStartHomeStub> createState() => _ColdStartHomeStubState();
}

class _ColdStartHomeStubState extends State<_ColdStartHomeStub> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRun(context);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('home')));
}
