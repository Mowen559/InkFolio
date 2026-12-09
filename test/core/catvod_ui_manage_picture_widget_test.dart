import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/player/player_picture_config_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_picture_sheet.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_resource_manage_sheet.dart';

class _FakeMpvWidgetPlayer {
  final Map<String, String> properties = {};

  Future<void> setProperty(String key, String value) async {
    properties[key] = value;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DslResourceManageSheet 与 PlayerPictureSheet 组件测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cat_ui_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'ui_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    testWidgets('DslResourceManageSheet 批量全选与删除', (tester) async {
      await tester.runAsync(() async {
        await DslResourceSourceStore.upsertAll(const [
          ToolkitResourceEntry(id: 'r1', kind: 'tvbox_cms', title: '资源A', baseUrl: 'https://a.example/vod'),
          ToolkitResourceEntry(id: 'r2', kind: 'tvbox_cms', title: '资源B', baseUrl: 'https://b.example/vod'),
        ]);
      });

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DslResourceManageSheet())));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      expect(find.text('资源A'), findsOneWidget);
      expect(find.text('资源B'), findsOneWidget);

      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除 (2)'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      final remaining = await tester.runAsync(() => DslResourceSourceStore.loadAll());
      expect(remaining, isEmpty);
    });

    testWidgets('PlayerPictureSheet 渲染当前参数并支持恢复默认', (tester) async {
      final fakePlayer = _FakeMpvWidgetPlayer();
      await tester.runAsync(() => PlayerPictureConfigService.saveConfig(const PictureEqConfig(brightness: 25)));

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlayerPictureSheet(player: fakePlayer))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      expect(find.text('+25'), findsOneWidget);
      await tester.tap(find.text('恢复默认'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      expect(fakePlayer.properties['brightness'], '0');
    });

    testWidgets('DeepPageRenderer 点击从订阅链接导入展开 Form/Input 并触发提交', (tester) async {
      final ruleFile = File(p.join('..', 'deepcloud-rules', 'rules', 'tool', 'toolkit-catvod-host', 'rule.json'));
      final pkg = DeepAppPackage.fromJson(jsonDecode(ruleFile.readAsStringSync()) as Map<String, dynamic>);
      final pageDef = pkg.mobilePages['home']!;

      var hostState = Map<String, dynamic>.from(pageDef.state);
      var hostForm = <String, dynamic>{};
      List<Map<String, dynamic>>? submittedActs;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (ctx, setHost) => Scaffold(
              body: DeepPageRenderer(
                pkg: pkg,
                root: pageDef.root,
                state: hostState,
                form: hostForm,
                onFormChanged: (f, v) => setHost(() => hostForm = {...hostForm, f: v}),
                onTriggerActions: (acts, {item, index, event}) {
                  setHost(() {
                    for (final a in acts) {
                      if (a['type'] == 'setState' && a['patch'] is Map) {
                        hostState = {...hostState, ...Map<String, dynamic>.from(a['patch'] as Map)};
                      } else if (a['type'] == 'submitForm') {
                        submittedActs = acts;
                      }
                    }
                  });
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('订阅导入成功'), findsNothing);
      expect(find.text('下载并导入'), findsNothing);

      await tester.tap(find.text('从订阅链接导入'));
      await tester.pumpAndSettle();

      expect(find.text('猫源订阅链接'), findsOneWidget);
      expect(find.text('下载并导入'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'https://9280.kstore.vip/cat/index.js.md5');
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载并导入'));
      await tester.pumpAndSettle();

      expect(hostForm['url'], 'https://9280.kstore.vip/cat/index.js.md5');
      expect(submittedActs, isNotNull);
      expect(submittedActs!.first['pipeline'], 'importSubscription');
    });
  });
}
