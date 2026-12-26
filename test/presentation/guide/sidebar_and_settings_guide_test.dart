import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_scripts.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/guide/feature_spotlight_overlay.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_feature_guide_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testAppDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    testAppDir = Directory.systemTemp.createTempSync('dc_guide_suite_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async {
        final dir = Directory(
            '${testAppDir.path}${Platform.pathSeparator}${call.method}')
          ..createSync(recursive: true);
        return dir.path;
      },
    );
  });

  tearDownAll(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await AppDatabase.invalidateAndResetDatabase();
    if (testAppDir.existsSync()) {
      try {
        testAppDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  tearDown(() {
    FeatureSpotlightOverlay.dismiss();
    FeatureGuideAnchorRegistry.instance.clearForTest();
    AppSettings.debugVarWriterOverride = null;
  });

  testWidgets(
      'HikerAccordionSidebar switches sections and resolves anchors during sidebar tour',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    final sampleRule = HikerRule(
      id: 'r_sample',
      title: '示例规则',
      url: 'https://example.com',
      author: 'tester',
      group: '工具',
      colType: 'movie_1',
    );

    final steps = FeatureGuideScripts.stepsForChapter(
      GuideChapter.sidebarGuide,
      isOfflineOnly: true,
    );
    expect(steps.any((s) => s.anchorId == FeatureGuideAnchors.sidebarNavApps),
        isTrue);
    expect(steps.any((s) => s.title == '导航 2：我的程序'), isTrue);
    expect(steps.any((s) => s.title == '导航 11：系统设置'), isTrue);
    final mcpSteps = FeatureGuideScripts.stepsForChapter(
      GuideChapter.mcpSetup,
      isOfflineOnly: true,
    );
    expect(mcpSteps.first.title, '第 1 步：从侧边栏进入系统设置');

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () {
                    FeatureSpotlightOverlay.show(
                      ctx,
                      steps: steps.take(6).toList(),
                      onPrepareStep: (step) async {
                        if (step.sidebarSectionName != null) {
                          FeatureGuideAnchorRegistry.instance
                              .requestSidebarSection(step.sidebarSectionName);
                        }
                      },
                    );
                  },
                  child: const Text('RunSidebarGuide'),
                ),
                Expanded(
                  child: HikerAccordionSidebar(
                    rules: [sampleRule],
                    currentRule: sampleRule,
                    onSelectRule: (_) {},
                    onRefreshRules: () {},
                    onOpenImport: () {},
                    onOpenSettings: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.sidebarNavHistory),
        isNotNull);
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.sidebarNavApps),
        isNotNull);

    await tester.tap(find.text('RunSidebarGuide'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    expect(find.text('导航 1：最近浏览（默认首屏）'), findsOneWidget);
    expect(FeatureGuideAnchorRegistry.instance.requestedSidebarSection.value,
        'history');
    expect(find.text('最近浏览'), findsWidgets);

    // Advance to 导航 2：我的程序 -> 搜索 -> 分组 -> 管理 -> 列表
    await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
    for (var j = 0; j < 5; j++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('导航 2：我的程序'), findsOneWidget);
    expect(FeatureGuideAnchorRegistry.instance.requestedSidebarSection.value,
        'apps');
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.sidebarAppsSearch),
        isNotNull);
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.sidebarAppsGroup),
        isNotNull);
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.sidebarAppsManage),
        isNotNull);
  });

  Future<Database> openIsolatedDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    return db;
  }

  testWidgets(
      'SyncPage exposes feature guide replay entry and dispatches guide request',
      (tester) async {
    late Database db;
    await tester.runAsync(() async {
      db = await openIsolatedDb();
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });
    });

    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MaterialApp(home: SyncPage()));
    await tester.pump(const Duration(milliseconds: 200));

    final mcpTileFinder = find.text('AI 助手与 MCP 网关');
    await tester.scrollUntilVisible(mcpTileFinder, 300,
        scrollable: find.byType(Scrollable).first);
    expect(mcpTileFinder, findsOneWidget);
    expect(
      FeatureGuideAnchorRegistry.instance
          .resolveTargetRect(FeatureGuideAnchors.settingsAgentMcp),
      isNotNull,
    );

    final tileFinder = find.text('新手功能引导');
    await tester.scrollUntilVisible(tileFinder, 300,
        scrollable: find.byType(Scrollable).first);
    expect(tileFinder, findsOneWidget);

    await tester.tap(tileFinder);
    await tester.pump();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    expect(FeatureGuideAnchorRegistry.instance.pendingGuideRequest.value,
        isNotNull);
    expect(
        FeatureGuideAnchorRegistry.instance.pendingGuideRequest.value!.chapter,
        isNull);
  });

  testWidgets(
      'HomeFeatureGuideHelper.runColdStartSequence respects agreement & completion state',
      (tester) async {
    AppSettings.debugVarWriterOverride = (_, __) async {};
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    await AppSettings.instance.setUserAgreementStateForTest(
      version: AppSettings.currentUserAgreementVersion,
      featureGuideVersion: '',
      persist: false,
    );

    final actions = HomeGuideActions(
      onReloadRules: () async {},
      onSwitchRule: (_) {},
      currentRule: () => null,
      hasRules: () => false,
      isSidebarOpen: () => false,
      openSidebar: () {},
      closeSidebar: () {},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => HomeFeatureGuideHelper.runColdStartSequence(
                ctx,
                actions,
                waitChangelogOverride: () async {},
                marketOnboardingOverride: (_) async {},
                repoUrlResolverOverride: () async => '',
                startupSupportOpenerOverride: (_) async => false,
              ),
              child: const Text('ColdStart'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('ColdStart'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('墨海云笈 · 新手功能引导'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guide_hub_dismiss_btn')));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.hasCompletedFeatureGuide, isTrue);

    // Subsequent cold start does not re-open the guide hub
    await tester.tap(find.text('ColdStart'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('墨海云笈 · 新手功能引导'), findsNothing);
  });

  testWidgets(
      'Import tour navigates to RulesManagerPage, opens RuleImportDialog, highlights controls, and cleans up on skip',
      (tester) async {
    late Database db;
    await tester.runAsync(() async {
      db = await openIsolatedDb();
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });
    });

    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    AppSettings.debugVarWriterOverride = (_, __) async {};
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    bool sidebarOpen = false;
    final actions = HomeGuideActions(
      onReloadRules: () async {},
      onSwitchRule: (_) {},
      currentRule: () => null,
      hasRules: () => false,
      isSidebarOpen: () => sidebarOpen,
      openSidebar: () => sidebarOpen = true,
      closeSidebar: () => sidebarOpen = false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => HomeFeatureGuideHelper.startTour(
                  ctx,
                  actions,
                  chapter: GuideChapter.importGuide,
                ),
                child: const Text('StartImportTour'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('StartImportTour'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 80));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
    }
    await tester.pump();
    expect(sidebarOpen, isFalse);
    expect(find.text('方式一：从规则仓库一键导入'), findsOneWidget);
    expect(find.text('规则仓库一键导入'), findsOneWidget);
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.rulesEmptyRepoBtn),
        isNotNull);

    // Step 2: highlights empty import button
    await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('方式二：导入口令'), findsOneWidget);

    // Step 3: automatically pops open RuleImportDialog and brings spotlight above it
    await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('口令导入窗：输入框位置'), findsOneWidget);
    expect(find.text('导入小程序口令'), findsOneWidget);
    expect(
        FeatureGuideAnchorRegistry.instance
            .resolveTargetRect(FeatureGuideAnchors.ruleImportInput),
        isNotNull);

    // Skipping cleans up demo dialog and demo RulesManagerPage back to Home
    await tester.tap(find.byKey(const ValueKey('guide_skip_btn')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('导入小程序口令'), findsNothing);
    expect(find.text('StartImportTour'), findsOneWidget);
  });
}
