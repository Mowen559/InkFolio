import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/rule_sources_subpage.dart';
import 'package:deepcloud_mobile/presentation/toolkits/source_management_page.dart';
import 'package:deepcloud_mobile/presentation/toolkits/yunshen_source_store.dart';

String _shellJson(String id, String name, {List<String> roles = const []}) => jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': id, 'name': name, 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell'},
      if (roles.isNotEmpty) 'roles': roles,
      'pages': {
        'home': {
          'title': name,
          'root': {'type': 'Container', 'props': {}},
        },
      },
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('侧边栏独立「源管理」跳转与影客/枕音/云深三端测试', () {
    late Directory tempDir;
    late Database db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('src_mgmt_3apps_');
      YunshenSourceStore.testRuleFilesDirOverride = tempDir.path;
      db = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'src_mgmt.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      CloudAuthService.instance.setSessionForTesting(
        loggedIn: false,
        offlineGuestMode: true,
      );
    });

    tearDown(() async {
      YunshenSourceStore.testRuleFilesDirOverride = null;
      CloudAuthService.instance.setSessionForTesting(
        loggedIn: false,
        offlineGuestMode: false,
      );
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    testWidgets('仅显示已安装的影客/枕音/云深三个小程序，分别治理各自真实数据源且不展示订阅源', (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final yingkeRule = HikerRule(
        id: 'biecuile-shell-template',
        title: '影客',
        url: 'deepapp://biecuile-shell-template',
        type: 'deep_app',
        sourceJson: _shellJson('biecuile-shell-template', '影客'),
      );
      final zhenyinRule = HikerRule(
        id: 'zhenyin-music',
        title: '枕音',
        url: 'deepapp://zhenyin-music',
        type: 'deep_app',
        sourceJson: _shellJson('zhenyin-music', '枕音', roles: ['audio-discover', 'audio-search']),
      );
      final yunshenRule = HikerRule(
        id: 'rule-yunshen',
        title: '云深',
        url: 'deepapp://rule-yunshen',
        type: 'deep_app',
        sourceJson: _shellJson('rule-yunshen', '云深', roles: ['searchable-source']),
      );
      final otherApp = HikerRule(
        id: 'ysc-vod-matrix',
        title: '影仓',
        url: 'deepapp://ysc-vod-matrix',
        type: 'deep_app',
        sourceJson: _shellJson('ysc-vod-matrix', '影仓'),
      );
      final plainRule = HikerRule(
        id: 'plain_hiker_site',
        title: '普通单站规则',
        url: 'https://plain-site.example/',
        type: 'video',
      );

      await tester.runAsync(() async {
        await AppDatabase.instance.insertOrUpdateRulesBatch([
          yingkeRule,
          zhenyinRule,
          yunshenRule,
          otherApp,
          plainRule,
        ]);
        await DslResourceSourceStore.upsert(
          const ToolkitResourceEntry(
            id: 'vod_yk_1',
            kind: 'tvbox_cms',
            domain: 'video',
            title: '影客影视站点',
            baseUrl: 'https://vod.example/api.php/provide/vod/',
          ),
        );
        await DslResourceSourceStore.upsert(
          const ToolkitResourceEntry(
            id: 'app_zhenyin-music__kw',
            kind: 'app_contributed_source',
            domain: 'audio',
            originType: UnifiedSourceDomain.originRuleRegistered,
            ownerAppId: 'zhenyin-music',
            title: '枕音 · 酷我音乐通道',
          ),
        );
        await DslResourceSourceStore.upsert(
          const ToolkitResourceEntry(
            id: 'audio_custom_demo',
            kind: 'audio_custom_script',
            domain: 'audio',
            title: '开源自定义音源脚本',
            scriptCode: 'module.exports = {}',
          ),
        );
        await YunshenSourceStore.importRawJson(jsonEncode([
          {'name': '示例盘搜', 'basicUrl': 'https://search.example/'},
        ]));
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikerAccordionSidebar(
              rules: [yingkeRule, zhenyinRule, yunshenRule, otherApp, plainRule],
              currentRule: yingkeRule,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
              onOpenSettings: () {},
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 「源管理」侧边栏按钮已暂行隐藏
      expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsNothing);
      expect(find.text('源管理'), findsNothing);

      // 底层 SourceManagementPage 保留完整能力，直达打开后仍仅纳管影客/枕音/云深三大核心程序
      await tester.pumpWidget(
        MaterialApp(
          home: SourceManagementPage(
            rules: [yingkeRule, zhenyinRule, yunshenRule, otherApp, plainRule],
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        if (find.byType(SourceManagementPage).evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.byType(SourceManagementPage), findsOneWidget);
      expect(find.byType(RuleSourcesSubpage), findsNothing);

      // 严格仅列出 影客、枕音、云深 三个小程序，其余一概不硬套
      expect(find.byKey(const ValueKey('source_app_item_biecuile-shell-template')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_app_item_zhenyin-music')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_app_item_rule-yunshen')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_app_item_ysc-vod-matrix')), findsNothing);
      expect(find.byKey(const ValueKey('source_app_item_plain_hiker_site')), findsNothing);

      // 1) 影客只见影客数据源
      expect(find.text('影客影视站点'), findsOneWidget);
      expect(find.text('枕音 · 酷我音乐通道'), findsNothing);
      expect(find.text('示例盘搜'), findsNothing);

      // 2) 枕音只见枕音自带通道 + 外部音频源
      await tester.tap(find.byKey(const ValueKey('source_app_item_zhenyin-music')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('枕音 · 酷我音乐通道'), findsOneWidget);
      expect(find.text('开源自定义音源脚本'), findsOneWidget);
      expect(find.text('影客影视站点'), findsNothing);
      expect(find.text('添加音源'), findsOneWidget);

      // 3) 云深读写 aliSimpleRules.json 搜源规则并可切换启用开关
      await tester.tap(find.byKey(const ValueKey('source_app_item_rule-yunshen')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('示例盘搜'), findsOneWidget);
      expect(find.text('导入 JSON'), findsOneWidget);

      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      List<Map<String, dynamic>>? updated;
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        updated = await tester.runAsync(() => YunshenSourceStore.loadRules());
        if (updated?.first['forbidden'] == true) break;
      }
      expect(updated!.first['forbidden'], isTrue);
    });
  });
}
