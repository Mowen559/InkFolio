import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_shell_source_mount_sheet.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DslSourceProjectionService 纯净源投影、兼容评估与按壳挂载测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('proj_tk_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'proj.db'),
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
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    List<HikerRule> sampleRules() => [
          HikerRule(
            id: 'toolkit-env-detector',
            title: '运行环境检测工具包',
            url: '',
            type: 'deep_app',
            sourceJson: jsonEncode({
              'kind': 'DeepApp',
              'engine': 'deep-dsl-v1',
              'app': {'id': 'toolkit-env-detector', 'name': '环境检测', 'version': 1, 'entryPage': 'home'},
              'pipelines': {'probeAll': {'steps': []}},
            }),
          ),
          HikerRule(
            id: 'ysc-vod-matrix',
            title: '影视多源矩阵',
            url: '',
            type: 'deep_app',
            sourceJson: jsonEncode({
              'kind': 'DeepApp',
              'engine': 'deep-dsl-v1',
              'app': {'id': 'ysc-vod-matrix', 'name': '影视矩阵', 'version': 1, 'entryPage': 'home'},
              'pipelines': {'fetchHome': {'steps': []}, 'fetchDetail': {'steps': []}},
            }),
          ),
          HikerRule(
            id: 'hiker_video_ok',
            title: '兼容影视规则',
            url: 'https://vod.example/list?pg=fypage',
            group: '影视',
            findRule: 'js:setResult([])',
            detailFindRule: 'js:setResult([])',
          ),
          HikerRule(
            id: 'hiker_novel_skip',
            title: '起点小说规则',
            url: 'https://book.example/list',
            group: '小说',
            findRule: 'js:setResult([])',
            detailFindRule: 'js:setResult([])',
          ),
          HikerRule(
            id: 'hiker_webview_exp',
            title: '纯网页嗅探规则',
            url: 'https://web.example',
            group: '视频',
            findRule: 'js:x5WebView("https://web.example")',
            detailFindRule: '',
          ),
        ];

    test('纯净模式自动过滤工具包及未挂载海阔规则，并对原生源按标准分组排序', () {
      const tkEntries = [
        ToolkitResourceEntry(id: 'nd_1', kind: 'alist', title: '我的 AList', baseUrl: 'http://127.0.0.1:5244'),
        ToolkitResourceEntry(id: 'emby_1', kind: 'emby', title: '家庭 Emby', baseUrl: 'http://127.0.0.1:8096'),
        ToolkitResourceEntry(id: 'py_1', kind: 'tvbox_py', title: 'Py爬虫', baseUrl: '/a.py'),
      ];

      final projected = DslSourceProjectionService.projectSources(
        hostAppId: 'biecuile-shell-template',
        toolkitSources: tkEntries,
        rules: sampleRules(),
      );

      final ids = projected.map((e) => e['id']).toList();
      expect(ids, containsAll(['emby_1', 'py_1', 'nd_1', 'ysc-vod-matrix']));
      expect(ids, isNot(contains('toolkit-env-detector')));
      expect(ids, isNot(contains('hiker_video_ok')));
      expect(ids, isNot(contains('hiker_novel_skip')));
      expect(ids, isNot(contains('hiker_webview_exp')));
      // 验证排序顺序：媒体服务器 -> TVBox / 爬虫 -> 网盘挂载 -> 多源矩阵
      expect(projected.first['group'], '媒体服务器');
      expect(projected[1]['group'], 'TVBox / 爬虫');
      expect(projected[2]['group'], '网盘挂载');
    });

    test('智能兼容模式与显式挂载白名单精确放行兼容海阔规则且永久排除小说/工具类', () async {
      final rules = sampleRules();
      expect(DslSourceProjectionService.evaluateHikerCompatibility(rules[2]), HikerCompatTier.compatible);
      expect(DslSourceProjectionService.evaluateHikerCompatibility(rules[3]), HikerCompatTier.excluded);
      expect(DslSourceProjectionService.evaluateHikerCompatibility(rules[4]), HikerCompatTier.experimental);

      // 显式挂载在纯净模式下仅放行指定 ID
      await DslSourceProjectionService.saveScopeConfig(
        'biecuile-shell-template',
        const ShellSourceScopeConfig(policy: ShellSourceScopePolicy.pure, mountedRuleIds: {'hiker_video_ok'}),
      );
      final loaded = await DslSourceProjectionService.loadScopeConfig('biecuile-shell-template');
      expect(loaded.mountedRuleIds, {'hiker_video_ok'});

      final compatProjected = DslSourceProjectionService.projectSources(
        hostAppId: 'biecuile-shell-template',
        scope: const ShellSourceScopeConfig(policy: ShellSourceScopePolicy.compatible),
        rules: rules,
      );
      final ids = compatProjected.map((e) => e['id']).toList();
      expect(ids, contains('hiker_video_ok'));
      expect(ids, isNot(contains('hiker_novel_skip')));
      expect(ids, isNot(contains('hiker_webview_exp')));
    });

    testWidgets('DslShellSourceMountSheet 切换模式并勾选挂载后持久化成功', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslShellSourceMountSheet(
              appId: 'biecuile-shell-template',
              rulesLoaderOverride: () async => sampleRules(),
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.text('源展示策略与海阔规则挂载'), findsOneWidget);
      expect(find.text('兼容影视规则'), findsOneWidget);
      expect(find.text('起点小说规则'), findsNothing); // 已自动排除小说类

      await tester.tap(find.text('智能兼容'));
      await tester.pump();
      await tester.tap(find.text('兼容影视规则'));
      await tester.pump();
      await tester.tap(find.text('应用并刷新'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      final saved = await tester.runAsync(() => DslSourceProjectionService.loadScopeConfig('biecuile-shell-template'));
      expect(saved!.policy, ShellSourceScopePolicy.compatible);
      expect(saved.mountedRuleIds, {'hiker_video_ok'});
    });
  });
}
