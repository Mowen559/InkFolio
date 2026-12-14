import 'dart:convert';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _buildHomeRuleV2Command(Map<String, dynamic> payload) {
  final title = payload['title'] ?? '测试小程序';
  final b64 = base64Encode(utf8.encode(jsonEncode(payload)));
  return '海阔视界规则分享，当前分享的是：小程序【$title】￥home_rule_v2￥base64://@$title@$b64';
}

Future<Database> _openInMemoryTestDb() {
  return databaseFactoryFfiNoIsolate.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 8,
      onCreate: DatabaseSchemaMigrator.createDB,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database rawDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    AppDatabase.clearMemoryRuleCache();
    RuleImportService.changeNotifier.consumePendingOpenRule();
    rawDb = await _openInMemoryTestDb();
    AppDatabase.instance.setDatabaseForTesting(rawDb);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await rawDb.close();
  });

  group('算法分组推荐与导入分组归属测试', () {
    test('多维特征推荐准确识别 工具/影视/漫画/小说/音乐/听书/模板', () {
      final toolRec = RuleGroupRecommender.recommendFromPreview(
        title: '规则生成器Pro',
        rawText: '云6oooole/xxxxxx/abc\n小程序：规则生成器Pro',
      );
      expect(toolRec.recommendedGroup, equals('工具'));
      expect(toolRec.isConfident, isTrue);

      final videoRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 'v1',
        title: '蓝光追剧影院',
        url: 'https://v.test',
        className: '电影&电视剧&综艺',
      ));
      expect(videoRec.recommendedGroup, equals('影视'));

      final comicRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 'c1',
        title: '未知站点A',
        url: 'https://c.test',
        detailFindRule: 'js:setResult([{url:"pics://https://img.test/1.jpg"}])',
      ));
      expect(comicRec.recommendedGroup, equals('漫画'));

      final novelRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 'n1',
        title: '笔趣看书阁',
        url: 'https://n.test',
      ));
      expect(novelRec.recommendedGroup, equals('小说'));

      final musicRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 'm1',
        title: '无损音乐歌词台',
        url: 'https://m.test',
      ));
      expect(musicRec.recommendedGroup, equals('音乐'));

      final audioRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 'a1',
        title: '蜻蜓有声听书',
        url: 'https://a.test',
      ));
      expect(audioRec.recommendedGroup, equals('听书'));

      final tplRec = RuleGroupRecommender.recommendForRule(HikerRule(
        id: 't1',
        title: '模板·Q',
        url: 'hiker://empty',
      ));
      expect(tplRec.recommendedGroup, equals('模板'));
    });

    test('导入规则默认不篡改当前激活小程序，且支持算法推荐分组与手动分组覆盖', () async {
      final orig = HikerRule(
        id: 'rule_orig',
        title: '原有主力影视',
        url: 'https://orig.test',
        group: '影视',
      );
      await AppDatabase.instance.insertOrUpdateRule(orig);
      await AppDatabase.instance.setActiveRuleId(orig.id);

      final cmdTool = _buildHomeRuleV2Command({
        'title': '规则生成器Pro',
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([])',
      });
      final autoRes = await RuleImportService.instance.parseAndImport(
        cmdTool,
        useAutoGroupRecommendation: true,
      );
      expect(autoRes.success, isTrue);
      expect(autoRes.rules.first.group, equals('工具'));
      expect(await AppDatabase.instance.getActiveRuleId(), equals('rule_orig'));

      final cmdCustom = _buildHomeRuleV2Command({
        'title': '毒舌电影',
        'url': 'https://ds.test',
        'find_rule': 'js:setResult([])',
      });
      final customRes = await RuleImportService.instance.parseAndImport(
        cmdCustom,
        targetGroup: '我的私藏',
      );
      expect(customRes.success, isTrue);
      expect((await AppDatabase.instance.getRuleByTitle('毒舌电影'))?.group, equals('我的私藏'));
      expect(await AppDatabase.instance.getActiveRuleId(), equals('rule_orig'));
    });
  });

  group('UI 导入分组选择与“打开/不打开”防自动跳转交互测试', () {
    testWidgets('导入时展示算法推荐分组并支持手动改选，点击「不打开」停留在管理页绝不跳转', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final orig = HikerRule(id: 'r_orig', title: '初始小程序', url: 'https://init.test', group: '影视');
      await AppDatabase.instance.insertOrUpdateRule(orig);
      await AppDatabase.instance.setActiveRuleId(orig.id);

      HikerRule? openedRule;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (rootCtx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(rootCtx).push(
                  MaterialPageRoute(
                    builder: (_) => RulesManagerPage(
                      onRuleSelected: (r) {
                        openedRule = r;
                        Navigator.of(rootCtx).pop();
                      },
                    ),
                  ),
                ),
                child: const Text('进入管理'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('进入管理'));
      await tester.pumpAndSettle();
      expect(find.text('管理'), findsOneWidget);

      await tester.tap(find.byTooltip('新建与导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入规则口令'));
      await tester.pumpAndSettle();

      final cmd = _buildHomeRuleV2Command({
        'title': '规则生成器Pro',
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([])',
      });
      await tester.enterText(find.byType(TextField).last, cmd);
      await tester.pumpAndSettle();

      expect(find.textContaining('算法推荐：「工具」'), findsOneWidget);
      expect(find.text('工具 · 推荐'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小说').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('确认导入'));
      await tester.pumpAndSettle();

      expect(find.text('小程序导入成功'), findsOneWidget);
      expect(find.text('不打开'), findsOneWidget);
      expect(find.text('立即打开'), findsOneWidget);

      await tester.tap(find.text('不打开'));
      await tester.pumpAndSettle();

      expect(find.text('管理'), findsOneWidget);
      expect(openedRule, isNull);
      expect(await AppDatabase.instance.getActiveRuleId(), equals('r_orig'));
      expect((await AppDatabase.instance.getRuleByTitle('规则生成器Pro'))?.group, equals('小说'));
      expect(find.text('打开'), findsOneWidget);
    });

    testWidgets('导入成功后点击「立即打开」显式激活该小程序并跳转返回主页', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final orig = HikerRule(id: 'r_orig', title: '初始小程序', url: 'https://init.test', group: '影视');
      await AppDatabase.instance.insertOrUpdateRule(orig);
      await AppDatabase.instance.setActiveRuleId(orig.id);

      HikerRule? openedRule;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (rootCtx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(rootCtx).push(
                  MaterialPageRoute(
                    builder: (_) => RulesManagerPage(
                      onRuleSelected: (r) {
                        openedRule = r;
                        Navigator.of(rootCtx).pop();
                      },
                    ),
                  ),
                ),
                child: const Text('进入管理'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('进入管理'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('新建与导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入规则口令'));
      await tester.pumpAndSettle();

      final cmd = _buildHomeRuleV2Command({
        'title': '规则生成器Pro',
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([])',
      });
      await tester.enterText(find.byType(TextField).last, cmd);
      await tester.pumpAndSettle();

      await tester.tap(find.text('确认导入'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('立即打开'));
      await tester.pumpAndSettle();

      expect(openedRule, isNotNull);
      expect(openedRule!.title, equals('规则生成器Pro'));
      expect(openedRule!.group, equals('工具'));
      expect(await AppDatabase.instance.getActiveRuleId(), equals(openedRule!.id));
      expect(find.text('进入管理'), findsOneWidget);
    });
  });
}
