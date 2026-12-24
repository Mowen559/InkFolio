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

      // 「源管理」侧边栏按钮已重新暴露，点击可直接进入源管理页
      expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsOneWidget);
      expect(find.text('源管理'), findsOneWidget);

      // 底层 SourceManagementPage 保留完整能力，直达打开后仍仅纳管影客/枕音/云深三大核心程序
      await tester.pumpWidget(
        MaterialApp(
          home: SourceManagementPage(
            rules: [yingkeRule, zhenyinRule, yunshenRule, otherApp, plainRule],
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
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

      // 2) 枕音按通用四角色分组展示（搜索通道 / 解析能力），并显示未探测平台提示
      await tester.tap(find.byKey(const ValueKey('source_app_item_zhenyin-music')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('source_role_group_search')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_role_group_resolve')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_role_group_discover')), findsNothing);
      expect(find.text('搜索通道'), findsOneWidget);
      expect(find.text('解析能力'), findsOneWidget);
      expect(find.text('未探测到平台'), findsOneWidget);
      expect(find.text('枕音 · 酷我音乐通道'), findsOneWidget);
      expect(find.text('开源自定义音源脚本'), findsOneWidget);
      expect(find.textContaining('来自规则 · 来自'), findsNothing);
      expect(find.text('影客影视站点'), findsNothing);
      expect(find.text('添加音源'), findsOneWidget);

      // 切换至「公共源池」视图仅展示外部源，不包含自带通道
      await tester.tap(find.text('公共源池'));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('公共源池（全局资产）'), findsOneWidget);
      expect(find.text('开源自定义音源脚本'), findsOneWidget);
      expect(find.text('枕音 · 酷我音乐通道'), findsNothing);

      await tester.tap(find.text('应用与授权'));
      await tester.pump(const Duration(milliseconds: 120));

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

    testWidgets('自动发现声明 contributes.sources 的 DSL 小程序及存在本地文件的集合型规则，隐藏无注入规则', (tester) async {
      final declaredDsl = HikerRule(
        id: 'demo-declared-dsl',
        title: '声明式新应用',
        url: '',
        type: 'deep_app',
        sourceJson: jsonEncode({
          'kind': 'DeepApp',
          'schemaVersion': 3,
          'app': {'id': 'demo-declared-dsl', 'name': '声明式新应用', 'version': '1.0.0'},
          'entry': 'home',
          'pages': {'home': {'layout': []}},
          'contributes': {
            'sources': [
              {'id': 's1', 'title': '示例通道', 'domain': 'video'},
            ],
          },
        }),
      );
      final juyueRule = HikerRule(
        id: 'rule-juyue-demo',
        title: '聚阅示例',
        url: 'hiker://empty',
        sourceJson: jsonEncode({
          'sourceStoreAdapter': {
            'id': 'juyue-demo',
            'filePath': 'hiker://files/rules/Src/Juyue/jiekou.json',
            'subtitle': '集合接口',
            'fields': {'idKey': 'id', 'nameKey': 'name', 'urlKey': 'url', 'disabledKey': 'forbidden'},
          },
        }),
      );
      final missingAdapterRule = HikerRule(
        id: 'rule-missing-file',
        title: '无本地文件规则',
        url: 'hiker://empty',
        sourceJson: jsonEncode({
          'sourceStoreAdapter': {
            'id': 'missing-demo',
            'filePath': 'hiker://files/rules/DoesNotExist/list.json',
          },
        }),
      );
      final plainRule = HikerRule(id: 'plain_only', title: '普通单站', url: 'https://plain.example');

      await tester.runAsync(() async {
        final jkFile = File('${tempDir.path}/rules/Src/Juyue/jiekou.json');
        await jkFile.parent.create(recursive: true);
        await jkFile.writeAsString(jsonEncode([
          {'id': 'k1', 'name': '聚阅示例接口', 'url': 'https://jk.example', 'forbidden': false},
        ]));
      });

      await tester.pumpWidget(
        MaterialApp(
          home: SourceManagementPage(
            rules: [declaredDsl, juyueRule, missingAdapterRule, plainRule],
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.byKey(const ValueKey('source_app_item_demo-declared-dsl')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_app_item_rule-juyue-demo')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_app_item_rule-missing-file')), findsNothing);
      expect(find.byKey(const ValueKey('source_app_item_plain_only')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('source_app_item_rule-juyue-demo')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('聚阅示例接口'), findsOneWidget);
    });
  });
}
