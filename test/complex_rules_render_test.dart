import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

@Timeout(Duration(seconds: 45))
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic>? juyueRow;
  Map<String, dynamic>? yunpanRow;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dbPath = r'D:\deepcloud\backend\engine-service\hikerV8.66(1)\hiker_54.db';
    if (!File(dbPath).existsSync()) {
      print('[Skip] 外部调试数据库不存在，安全跳过外部库依赖用例: $dbPath');
      return;
    }
    try {
      final db = await databaseFactory.openDatabase(dbPath);
      final juyueList = await db.query('articlelistrule', where: 'id = ?', whereArgs: [84]);
      if (juyueList.isNotEmpty) juyueRow = juyueList.first;
      final yunpanList = await db.query('articlelistrule', where: 'id = ?', whereArgs: [1760]);
      if (yunpanList.isNotEmpty) yunpanRow = yunpanList.first;
      await db.close();
    } catch (e) {
      print('[Skip] 外部调试库读取异常: $e');
    }
  });

  group('复杂规则全真沙箱执行与真实 UI Widget 渲染断言', () {
    test('测试《聚阅√》(ID: 84) 执行并分析其输出条目', () async {
      if (juyueRow == null) {
        print('[Skip] 未能从本地库载入聚阅规则，跳过断言');
        return;
      }
      final row = juyueRow!;
      print('\n[聚阅√] 规则载入: ${row['title']} (URL: ${row['url']})');

      final rule = HikerRule(
        id: row['id'].toString(),
        title: row['title'].toString(),
        author: row['author']?.toString() ?? '',
        version: row['version']?.toString() ?? '1.0.0',
        url: row['url']?.toString() ?? '',
        findRule: row['find_rule']?.toString(),
        pages: row['pages']?.toString(),
        preRule: row['prerule']?.toString() ?? row['pre_rule']?.toString(),
      );

      await AppDatabase.instance.clearVar('${rule.title}@first');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url, page: 1);

      print('开始执行 聚阅√ find_rule...');
      final items = await engine.executeHome();
      print('【聚阅√ 执行结果】产出条目总数: ${items.length}');

      final Map<String, int> colStats = {};
      for (final it in items) {
        colStats[it.colType.code] = (colStats[it.colType.code] ?? 0) + 1;
      }
      print('【聚阅√ col_type 统计分布】: $colStats');

      for (int i = 0; i < items.length && i < 15; i++) {
        print('  [$i] 样式: ${items[i].colType.code} | 标题: ${items[i].title} | 链接: ${items[i].url}');
      }

      engine.dispose();
      expect(items.isNotEmpty, isTrue);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('测试《云盘君.简》(ID: 1760) 执行并分析其输出条目', () async {
      if (yunpanRow == null) {
        print('[Skip] 未能从本地库载入云盘君规则，跳过断言');
        return;
      }
      expect(yunpanRow, isNotNull);
      final row = yunpanRow!;
      print('\n[云盘君.简] 规则载入: ${row['title']} (URL: ${row['url']})');

      final rule = HikerRule(
        id: row['id'].toString(),
        title: row['title'].toString(),
        author: row['author']?.toString() ?? '',
        version: row['version']?.toString() ?? '1.0.0',
        url: row['url']?.toString() ?? '',
        findRule: row['find_rule']?.toString(),
        pages: row['pages']?.toString(),
        preRule: row['prerule']?.toString() ?? row['pre_rule']?.toString(),
      );

      await AppDatabase.instance.clearVar('${rule.title}@first');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url, page: 1);

      print('开始执行 云盘君.简 find_rule...');
      final items = await engine.executeHome();
      print('【云盘君.简 执行结果】产出条目总数: ${items.length}');

      final Map<String, int> colStats = {};
      for (final it in items) {
        colStats[it.colType.code] = (colStats[it.colType.code] ?? 0) + 1;
      }
      print('【云盘君.简 col_type 统计分布】: $colStats');

      for (int i = 0; i < items.length && i < 15; i++) {
        print('  [$i] 样式: ${items[i].colType.code} | 标题: ${items[i].title} | 链接: ${items[i].url}');
      }

      engine.dispose();
      expect(items.isNotEmpty, isTrue);
    }, timeout: const Timeout(Duration(seconds: 30)));

    testWidgets('真实 Widget 树泵入渲染测试：聚阅与云盘君多样式条目', (tester) async {
      // 模拟聚阅和云盘君的高频复杂条目
      final sampleItems = [
        // 1. 富文本标题带 HTML 标签与引号
        RuleItem(
          title: '““””<b><font color="#33CC99">七猫小说</font></b>',
          desc: '优质正版源 · 每日连载',
          colType: ArticleColType.movie3,
          url: 'hiker://empty',
        ),
        // 2. 带角标与高亮的分类按钮
        RuleItem(
          title: '““””阿里云盘',
          desc: '已同步 128 条引擎',
          colType: ArticleColType.flexButton,
          url: 'toast://已选择阿里',
        ),
        // 3. 多列文本小按钮
        RuleItem(
          title: '第 1 集',
          colType: ArticleColType.text4,
          url: 'video://stream.m3u8',
        ),
        // 4. 横幅宽卡片
        RuleItem(
          title: '云盘君 · 极速搜索引擎',
          desc: '支持夸克、百度、115网盘极速聚合',
          colType: ArticleColType.pic1Card,
          url: 'hiker://empty',
        ),
        // 5. 居中提示卡片
        RuleItem(
          title: '—— 共检索到 188 条有效资源 ——',
          colType: ArticleColType.textCenter1,
          url: 'hiker://empty',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: sampleItems.map((it) => Builder(
                  builder: (ctx) => ColTypeResolver.buildItemWidget(
                    context: ctx,
                    item: it,
                    onTap: () {},
                  ),
                )).toList(),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      Finder findAnyText(String text) {
        return find.byWidgetPredicate((w) {
          if (w is Text) {
            final plain = w.data ?? w.textSpan?.toPlainText() ?? '';
            return plain.contains(text);
          }
          return false;
        });
      }

      // 验证富文本已被清洗，绝不将原生引号与 HTML 标签暴露在渲染层
      expect(find.text('““””<b><font color="#33CC99">七猫小说</font></b>'), findsNothing);
      expect(findAnyText('七猫小说'), findsOneWidget);
      expect(findAnyText('阿里云盘'), findsOneWidget);
      expect(findAnyText('第 1 集'), findsOneWidget);
      expect(findAnyText('云盘君 · 极速搜索引擎'), findsOneWidget);
      expect(findAnyText('共检索到 188 条有效资源'), findsOneWidget);
    });

    test('高危字符防护：URL/Input包含换行符、双引号、Unicode行分隔符U+2028时，initSandbox与global恒定稳定', () async {
      final dangerousRule = HikerRule(
        id: '9999',
        title: '测试"双引号"与换行\n规则',
        url: 'hiker://empty##"dangerous"\nurl\u2028line',
        findRule: 'js:var d = [{ title: "OK", url: MY_URL, col_type: "text_1" }]; setResult(d);',
      );

      final engine = HikerJsEngine(rule: dangerousRule);
      // 模拟详情页传入的各种恶劣 URL 与用户 input
      final dangerousUrl = 'hiker://page/detail?url="https://pan.quark.cn/s/xyz"\n&token=abc\r\n&sep=\u2028test';
      final dangerousInput = '输入带有"双引号"\n与换行\u2029的内容';

      await engine.initSandbox(
        currentUrl: dangerousUrl,
        input: dangerousInput,
        myCate: '分类"测试"\n1',
      );

      // 验证 global 和 window 存在且合法
      final checkGlobal = engine.jsRuntime.evaluate('typeof global !== "undefined" && typeof window !== "undefined" && global.MY_URL.length > 0;');
      expect(checkGlobal.stringResult, 'true');

      final items = await engine.executeHome();
      expect(items.isNotEmpty, isTrue);
      expect(items.first.title, 'OK');

      engine.dispose();
    });
  });
}
