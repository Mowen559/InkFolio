import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Worker Isolate 数据安全隔离与 ColType 契约测试', () {
    test('1. 验证未指定 col_type 的条目根据图片存在性正确兜底 text1 vs movie3', () {
      // 1.1 无图卡片（如代理选项、切源按钮、纯文本提示）
      final textItemJson = {
        'title': '选择代码库获取方式',
        'desc': '代理总数: 10',
        'url': 'hiker://empty',
      };
      final itemText = RuleItem.fromJson(textItemJson);
      expect(itemText.colType, ArticleColType.text1);
      expect(itemText.colType.spanCount, 60);

      // 1.2 有图卡片（影视封面、漫画封面）
      final picItemJson = {
        'title': '流浪地球2',
        'pic': 'https://image.test/poster.jpg',
        'url': 'https://movie.test/play',
      };
      final itemPic = RuleItem.fromJson(picItemJson);
      expect(itemPic.colType, ArticleColType.movie3);
      expect(itemPic.colType.spanCount, 20);

      // 1.3 显式指定 col_type 的条目不被兜底覆盖
      final explicitItemJson = {
        'title': '自定义按钮',
        'col_type': 'scroll_button',
      };
      final itemExplicit = RuleItem.fromJson(explicitItemJson);
      expect(itemExplicit.colType, ArticleColType.scrollButton);
    });

    test('2. 验证 HikerIsolateRunner 跨 Isolate 运行 initConfig 与 public_item 绝不崩溃', () async {
      final testDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
      AppDatabase.instance.setDatabaseForTesting(testDb);

      await testDb.execute('''
        CREATE TABLE IF NOT EXISTS hk_storage (
          storage_key TEXT PRIMARY KEY,
          storage_value TEXT,
          update_time INTEGER
        )
      ''');

      final rule = HikerRule(
        id: 'isolate_rule_test',
        title: 'Isolate并发测试规则',
        url: 'hiker://empty##fypage',
        findRule: """js:
          initConfig({
            '源地址': 'https://test.origin/Src.js',
            'token': 'abc123'
          });
          setPublicItem('公共Key', '公共Value');
          var readPublic = getPublicItem('公共Key', '');
          var d = [];
          d.push({
            title: '测试结果',
            desc: '读取到公共值: ' + readPublic
          });
          setResult(d);
        """,
      );

      final runner = HikerIsolateRunner(rule: rule);
      await runner.initSandbox(currentUrl: rule.url);

      final items = await runner.executeHome();
      expect(items.isNotEmpty, isTrue);
      expect(items.first.title, '测试结果');
      expect(items.first.desc, contains('读取到公共值: 公共Value'));
      expect(items.first.colType, ArticleColType.text1);

      // 等待异步落库完成
      await HikerIsolateRunner.drainStorageWrites();

      // 验证宿主数据库成功保存配置
      final savedConfig = await AppDatabase.instance.getRuleConfig(rule.title);
      expect(savedConfig['源地址'], 'https://test.origin/Src.js');
      expect(savedConfig['token'], 'abc123');

      // 验证宿主数据库成功保存公共变量
      final savedPublic = await AppDatabase.instance.getVar('__public__@公共Key');
      expect(savedPublic, '公共Value');

      runner.dispose();
      await testDb.close();
      AppDatabase.instance.setDatabaseForTesting(null);
    });
  });
}
