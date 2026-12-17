import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_import_service.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_models.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/web_editor_access_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_shell_source_mount_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PY 文件导入与影客默认发现测试', () {
    late Database rawDb;
    late Directory tempDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      AppDatabase.clearMemoryRuleCache();
      tempDir = await Directory.systemTemp.createTemp('py_import_hide_hiker_');
      rawDb = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(rawDb);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await rawDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('导入 .py 文件不入库为小程序，且默认进入影客可用数据源列表', () async {
      final pyFile = File(p.join(tempDir.path, 'my_cinema_spider.py'));
      await pyFile.writeAsString('class Spider:\n  def getName(self): return "MyCinema"\n');

      final result = await HikerArchiveImportService.instance.importFile(
        pyFile.path,
        sandboxRootOverride: p.join(tempDir.path, 'sandbox'),
      );

      expect(result.success, isTrue);
      expect(result.kind, HikerArchiveKind.pythonSource);
      expect(result.kind?.displayLabel, 'Python 扩展源');
      expect(result.importedRules, isEmpty);
      expect(result.assetFileCount, 1);

      // 不得出现在小程序 rules 表中
      final rules = await AppDatabase.instance.getAllRules();
      expect(rules, isEmpty);

      // 已进入底层工具资源库，并由影客在纯净模式下默认识别到
      final tkEntries = await DslResourceSourceStore.loadAll();
      expect(tkEntries.any((e) => e.kind == 'tvbox_py' && e.title == 'my_cinema_spider'), isTrue);

      final projected = DslSourceProjectionService.projectSources(
        hostAppId: 'biecuile-shell-template',
        toolkitSources: tkEntries,
        rules: rules,
      );
      expect(
        projected.any((s) => s['title'] == 'my_cinema_spider' && s['badge'] == 'TVBox/Py'),
        isTrue,
      );
    });
  });

  group('隐藏导入旧规则与界面零“海阔”文案测试', () {
    testWidgets('RulesManagerPage、侧边栏、Web IDE 弹窗与源挂载弹窗均隐藏非 DeepApp 且无“海阔”文案', (tester) async {
      final deepAppRule = HikerRule(
        id: 'deep_app_yingke',
        title: '影客',
        type: 'deep_app',
        url: 'deepapp://yingke',
        group: '影视',
      );
      final importedHikerRule = HikerRule(
        id: 'legacy_hiker_vod',
        title: '旧版导入源A',
        url: 'hiker://empty',
        group: '旧版分组',
        findRule: 'js:setResult([]);',
      );

      await tester.pumpWidget(MaterialApp(
        home: RulesManagerPage(initialRules: [deepAppRule, importedHikerRule]),
      ));
      await tester.pumpAndSettle();

      expect(find.text('影客'), findsOneWidget);
      expect(find.text('旧版导入源A'), findsNothing);
      expect(find.textContaining('海阔'), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HikerAccordionSidebar(
            rules: [deepAppRule, importedHikerRule],
            currentRule: deepAppRule,
            onSelectRule: (_) {},
            onRefreshRules: () {},
            onOpenImport: () {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
      await tester.pumpAndSettle();

      expect(find.text('影客'), findsOneWidget);
      expect(find.text('旧版导入源A'), findsNothing);
      expect(find.textContaining('海阔'), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => WebEditorAccessDialog.show(ctx),
              child: const Text('打开IDE'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开IDE'));
      await tester.pumpAndSettle();
      expect(find.text('网页版规则编辑器 (Web IDE)'), findsOneWidget);
      expect(find.textContaining('海阔'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      final mountDb = await tester.runAsync(() async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final db = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(version: 9, onCreate: DatabaseSchemaMigrator.createDB),
        );
        AppDatabase.instance.setDatabaseForTesting(db);
        return db;
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          AppDatabase.instance.setDatabaseForTesting(null);
          await mountDb?.close();
        });
      });

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DslShellSourceMountSheet(
            rulesLoaderOverride: () async => [importedHikerRule],
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();
      expect(find.text('源展示策略与扩展规则挂载'), findsOneWidget);
      expect(find.textContaining('海阔'), findsNothing);
    });
  });
}
