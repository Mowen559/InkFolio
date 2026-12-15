import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_sidebar_panel_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '.dart_tool/test_support_together_dsl_render',
    );
  });

  tearDown(() async {
    DslSidebarPanelHost.testAppResolver = null;
    await TogetherRoomService.instance.resetForTesting();
  });

  testWidgets('新版 together-room v3 DSL 在 330px 与 440px 侧栏宽度下无溢出渲染持久房入口', (tester) async {
    final jsonPath = File('../deepcloud-rules/rules/tool/together-room/rule.json').existsSync()
        ? '../deepcloud-rules/rules/tool/together-room/rule.json'
        : 'D:/deepcloud/deepcloud/deepcloud-rules/rules/tool/together-room/rule.json';
    final rawPkg = jsonDecode(File(jsonPath).readAsStringSync()) as Map<String, dynamic>;
    final pkg = DeepAppPackage.fromJson(rawPkg);
    DslSidebarPanelHost.testAppResolver = (appId) async => appId == 'together-room' ? pkg : null;

    final customExecutor = DslIsolateExecutor(
      appResolver: (appId) async => appId == 'together-room' ? pkg : null,
      capabilityPolicy: DslCapabilityPolicy(
        prompt: (_, __, ___) async => true,
      ),
    );

    for (final width in [300.0, 330.0, 440.0, 560.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 800,
              child: DslSidebarPanelHost(
                customExecutor: customExecutor,
                slot: const ContributedSlotDescriptor(
                  id: 'together_sidebar',
                  providerId: 'together-room',
                  slot: 'sidebar.panel',
                  label: '一起听·看',
                  entryPage: 'sidebar_room',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull, reason: 'width=$width 不应产生溢出或运行时异常');
      expect(find.text('固定一起听'), findsOneWidget);
      expect(find.text('固定一起看'), findsOneWidget);
      expect(find.text('口令加房'), findsOneWidget);
      expect(find.text('控播：仅房主'), findsOneWidget);
      expect(find.text('共享看'), findsOneWidget);
      expect(find.text('固定房'), findsOneWidget);
      expect(find.text('大厅'), findsOneWidget);
      expect(find.text('房间共享列表（点击一起看）'), findsOneWidget);

      await tester.tap(find.text('固定房'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'width=$width 切换固定房不应溢出');
      expect(find.text('我的固定房间（永久书签）'), findsOneWidget);

      await tester.tap(find.text('大厅'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'width=$width 切换大厅不应溢出');
      expect(find.text('公开大厅房间'), findsOneWidget);
      expect(find.text('新建公开'), findsOneWidget);

      await tester.tap(find.text('共享看'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'width=$width 切回共享看不应溢出');
      expect(find.text('房间共享列表（点击一起看）'), findsOneWidget);
    }
  });
}
