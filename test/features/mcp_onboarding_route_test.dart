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
    testAppDir = Directory.systemTemp.createTempSync('dc_mcp_guide_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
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

  testWidgets('MCP tour continues across settings and cleans up on exit',
      (tester) async {
    late Database db;
    await tester.runAsync(() async => db = await openIsolatedDb());
    addTearDown(() async {
      await tester.runAsync(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });
    });

    tester.view.physicalSize = const Size(1100, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    AppSettings.debugVarWriterOverride = (_, __) async {};
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: true);
    addTearDown(() => CloudAuthService.instance
        .setSessionForTesting(loggedIn: false, offlineGuestMode: false));

    var sidebarOpen = false;
    var settingsPageOpen = false;
    final restoreFocusNode = FocusNode(debugLabel: 'mcp-tour-home-focus');
    addTearDown(restoreFocusNode.dispose);
    late StateSetter setHostState;
    final actions = HomeGuideActions(
      onReloadRules: () async {},
      onSwitchRule: (_) {},
      currentRule: () => null,
      hasRules: () => false,
      isSidebarOpen: () => sidebarOpen,
      openSidebar: () => setHostState(() => sidebarOpen = true),
      closeSidebar: () => setHostState(() => sidebarOpen = false),
    );

    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, setState) {
        setHostState = setState;
        return Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                  child: settingsPageOpen
                      ? const SyncPage()
                      : const Center(child: Text('HomeView'))),
              if (sidebarOpen)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: 480,
                    child: HikerAccordionSidebar(
                      rules: const [],
                      currentRule: null,
                      onSelectRule: (_) {},
                      onRefreshRules: () {},
                      onOpenImport: () {},
                      onOpenSettings: () => setState(() {
                        settingsPageOpen = true;
                        sidebarOpen = false;
                      }),
                    ),
                  ),
                ),
              Positioned(
                top: 8,
                right: 8,
                child: Focus(
                  focusNode: restoreFocusNode,
                  child: TextButton(
                    onPressed: () => HomeFeatureGuideHelper.startTour(
                      context,
                      actions,
                      chapter: GuideChapter.mcpSetup,
                    ),
                    child: const Text('StartMcpTour'),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    ));

    await _startTourFromSettings(tester, restoreFocusNode);
    await tester.binding.handlePopRoute();
    await _pumpGuide(tester);
    expect(FeatureSpotlightOverlay.isShowing, isFalse);
    expect(find.text('启用本地 MCP 模式'), findsNothing);
    expect(find.text('AI 助手与 MCP 网关'), findsOneWidget);
    expect(AppSettings.instance.enableAgentMcpServer, isTrue);
    expect(AppSettings.instance.enableLanAgentBridge, isFalse);
    expect(FocusManager.instance.primaryFocus, same(restoreFocusNode));

    await _startTourFromSettings(tester, restoreFocusNode);
    await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
    await _pumpGuide(tester);
    expect(find.text('本地 MCP 已启用'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guide_skip_btn')));
    await _pumpGuide(tester);
    expect(FeatureSpotlightOverlay.isShowing, isFalse);
    expect(find.text('启用本地 MCP 模式'), findsNothing);
    expect(AppSettings.instance.enableAgentMcpServer, isTrue);
    expect(AppSettings.instance.enableLanAgentBridge, isFalse);
    expect(FocusManager.instance.primaryFocus, same(restoreFocusNode));
  });
}

Future<void> _startTourFromSettings(
    WidgetTester tester, FocusNode restoreFocusNode) async {
  restoreFocusNode.requestFocus();
  await tester.pump();
  await tester.tap(find.text('StartMcpTour'));
  await _pumpGuide(tester);
  expect(find.text('第 1 步：从侧边栏进入设置'), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('sidebar_nav_settings')));
  await _pumpGuide(tester);
  expect(find.text('第 2 步：打开 AI 助手与 MCP 网关'), findsOneWidget);
  await tester.tap(find.text('AI 助手与 MCP 网关').first);
  await _pumpGuide(tester);
  expect(find.text('启用本地 MCP 模式'), findsOneWidget);
}

Future<void> _pumpGuide(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}
