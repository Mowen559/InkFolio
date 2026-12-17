import 'dart:async';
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
import 'package:deepcloud_mobile/presentation/components/guide/feature_spotlight_overlay.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_feature_guide_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/agent_bridge_subpage.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';

class _McpGuideFlowHost extends StatefulWidget {
  const _McpGuideFlowHost();

  @override
  State<_McpGuideFlowHost> createState() => _McpGuideFlowHostState();
}

class _McpGuideFlowHostState extends State<_McpGuideFlowHost>
    with SingleTickerProviderStateMixin {
  int _navIndex = 0;
  late final AnimationController _drawerCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  @override
  void initState() {
    super.initState();
    _drawerCtrl.value = 1.0;
    FeatureGuideAnchorRegistry.instance.pendingGuideRequest
        .addListener(_onPendingGuide);
  }

  @override
  void dispose() {
    FeatureGuideAnchorRegistry.instance.pendingGuideRequest
        .removeListener(_onPendingGuide);
    _drawerCtrl.dispose();
    super.dispose();
  }

  HomeGuideActions _buildActions() => HomeGuideActions(
        onReloadRules: () async {},
        onSwitchRule: (_) {},
        currentRule: () => null,
        hasRules: () => false,
        isSidebarVisible: () =>
            _drawerCtrl.value > 0.001 ||
            _drawerCtrl.status == AnimationStatus.forward,
        isSidebarOpen: () =>
            _drawerCtrl.value >= 0.999 &&
            _drawerCtrl.status != AnimationStatus.reverse,
        openSidebar: () =>
            unawaited(_drawerCtrl.animateTo(1.0, curve: Curves.easeOutCubic)),
        closeSidebar: () =>
            unawaited(_drawerCtrl.animateTo(0.0, curve: Curves.easeOutCubic)),
        openSettings: () {
          unawaited(_drawerCtrl.animateTo(0.0, curve: Curves.easeOutCubic));
          if (mounted && _navIndex != 3) setState(() => _navIndex = 3);
        },
      );

  void _onPendingGuide() => HomeFeatureGuideHelper.handlePendingRequest(
        context,
        mounted: mounted,
        ensureHomeTab: () {
          if (_navIndex != 0) setState(() => _navIndex = 0);
        },
        actionsBuilder: _buildActions,
      );

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _navIndex == 3
            ? const SyncPage()
            : const Scaffold(body: Center(child: Text('HomeBody'))),
        HomeMinusOneDrawer(
          animation: _drawerCtrl,
          controller: _drawerCtrl,
          panelWidth: 560,
          rules: const [],
          currentRule: null,
          onSelectRule: (_) {},
          onRefreshRules: () {},
          onOpenImport: () {},
          onOpenSettings: () {
            unawaited(_drawerCtrl.animateTo(0.0, curve: Curves.easeOutCubic));
            setState(() => _navIndex = 3);
          },
          onClose: () =>
              unawaited(_drawerCtrl.animateTo(0.0, curve: Curves.easeOutCubic)),
        ),
      ],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testAppDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    testAppDir = Directory.systemTemp.createTempSync('dc_mcp_guide_flow_');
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
      '从侧边栏教程引导启动 MCP 接入：第 1 步保持侧栏展开定位系统设置，第 2 步收起侧栏进入设置定位 MCP 网关，点击后置顶第 3 步',
      (tester) async {
    late Database db;
    await tester.runAsync(() async => db = await openIsolatedDb());
    addTearDown(() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });
    });

    AppSettings.debugVarWriterOverride = (_, __) async {};
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MaterialApp(home: _McpGuideFlowHost()));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // 在侧边栏切换到「教程引导」并点击「MCP 接入」
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_guide')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.byKey(const ValueKey('tutorial_chapter_mcpSetup')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    // 第 1 步：侧边栏必须仍保持展开且已切回标准导航，能准确高亮「系统设置」
    expect(find.text('第 1 步：从侧边栏进入系统设置'), findsOneWidget);
    final settingsNavFinder =
        find.byKey(const ValueKey('sidebar_nav_settings'));
    expect(settingsNavFinder, findsOneWidget);
    final settingsRect = FeatureGuideAnchorRegistry.instance
        .resolveTargetRect(FeatureGuideAnchors.sidebarNavSettings);
    expect(settingsRect, isNotNull);
    expect(settingsRect!.isEmpty, isFalse);

    // 点击高亮的「系统设置」入口 -> 侧边栏收起、切到 SyncPage，进入第 2 步并高亮「AI 助手与 MCP 网关」
    await tester.tap(settingsNavFinder);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    expect(find.text('第 2 步：打开 AI 助手与 MCP 网关'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_settings')), findsNothing);
    final gatewayRect = FeatureGuideAnchorRegistry.instance
        .resolveTargetRect(FeatureGuideAnchors.settingsAgentMcp);
    expect(gatewayRect, isNotNull);
    expect(gatewayRect!.isEmpty, isFalse);

    // 点击「AI 助手与 MCP 网关」卡片 -> 推入 AgentBridgeSubpage 并自动推进置顶第 3 步
    await tester.tap(find.text('AI 助手与 MCP 网关'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    expect(find.byType(AgentBridgeSubpage), findsOneWidget);
    expect(
      find.textAny(['第 3 步：启用本地 MCP 模式', '本地 MCP 已启用']),
      findsOneWidget,
    );
    expect(
      FeatureGuideAnchorRegistry.instance
          .resolveTargetRect(FeatureGuideAnchors.agentMcpEnabled),
      isNotNull,
    );
  });

  testWidgets('MCP 引导第 1 步点击「下一步」也能收起侧边栏并跳转设置页定位第 2 步',
      (tester) async {
    late Database db;
    await tester.runAsync(() async => db = await openIsolatedDb());
    addTearDown(() async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });
    });

    AppSettings.debugVarWriterOverride = (_, __) async {};
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MaterialApp(home: _McpGuideFlowHost()));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.tap(find.byKey(const ValueKey('sidebar_nav_guide')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.byKey(const ValueKey('tutorial_chapter_mcpSetup')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('第 1 步：从侧边栏进入系统设置'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }

    expect(find.text('第 2 步：打开 AI 助手与 MCP 网关'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_settings')), findsNothing);
    expect(
      FeatureGuideAnchorRegistry.instance
          .resolveTargetRect(FeatureGuideAnchors.settingsAgentMcp),
      isNotNull,
    );
  });
}

extension _FinderAnyText on CommonFinders {
  Finder textAny(List<String> candidates) => byWidgetPredicate(
        (w) => w is Text && w.data != null && candidates.contains(w.data),
      );
}
