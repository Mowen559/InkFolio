import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

String? _findHikerDbPath() {
  final candidates = [
    r'D:\deepcloud\backend\engine-service\hikerV8.66(1)\hiker_54.db',
    r'd:\mowen\deepcloud\backend\engine-service\hikerV8.66(1)\hiker_54.db',
    '../backend/engine-service/hikerV8.66(1)/hiker_54.db',
    'backend/engine-service/hikerV8.66(1)/hiker_54.db',
  ];
  for (final p in candidates) {
    if (File(p).existsSync()) return p;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;
  });

  group('海阔复杂规则首屏通关与状态驱动分步测试', () {
    HikerRule? rule;

    setUp(() async {
      final dbPath = _findHikerDbPath();
      if (dbPath == null) return;
      try {
        final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
        final List<Map<String, dynamic>> rows = await db.query(
          'articlelistrule',
          where: 'id = ?',
          whereArgs: [1760],
        );
        await db.close();

        if (rows.isNotEmpty) {
          final row = rows.first;
          rule = HikerRule(
            id: row['id'].toString(),
            title: row['title'].toString(),
            author: row['author']?.toString() ?? '',
            version: row['version']?.toString() ?? '1.0.0',
            url: row['url']?.toString() ?? '',
            findRule: row['find_rule']?.toString(),
            pages: row['pages']?.toString(),
            preRule: row['prerule']?.toString() ?? row['pre_rule']?.toString(),
          );
        }
      } catch (e) {
        print('无法加载数据库规则: $e');
      }
    });

    test('步骤 1: 云盘君首屏免等待秒开，按钮标题直接变更为“我同意以上要求”', () async {
      if (rule == null) {
        print('跳过测试: 本地未找到 hiker_54.db (ID: 1760) 规则');
        return;
      }
      await AppDatabase.instance.clearVar('${rule!.title}@first');
      final engine = HikerJsEngine(rule: rule!);
      await engine.initSandbox(currentUrl: rule!.url, page: 1);

      final sw = Stopwatch()..start();
      final items = await engine.executeHome();
      sw.stop();

      print('\n[步骤 1] 耗时: ${sw.elapsedMilliseconds}ms, 产出条目数: ${items.length}');
      expect(sw.elapsedMilliseconds, lessThan(3000), reason: '20秒休眠必须被安全放行');
      expect(items.length, greaterThanOrEqualTo(4));

      final agreeBtn = items.last;
      print('  操作按钮标题: ${agreeBtn.title}');
      print('  操作按钮链接: ${agreeBtn.url}');
      expect(agreeBtn.title, contains('我同意以上要求'));
      expect(agreeBtn.url, contains('lazyRule'));
      await Future.delayed(const Duration(milliseconds: 150));
    });

    test('步骤 2: 模拟点击“我同意以上要求”执行 lazyRule，验证正确触发刷新与 toast 响应', () async {
      if (rule == null) {
        print('跳过测试: 本地未找到 hiker_54.db (ID: 1760) 规则');
        return;
      }
      final engine = HikerJsEngine(rule: rule!);
      bool refreshTriggered = false;
      engine.onRefresh = () {
        refreshTriggered = true;
      };
      await engine.initSandbox(currentUrl: rule!.url, page: 1);

      final lazyCode = '''
        setItem("first", "${rule!.version}");
        refreshPage();
        return "toast://感谢您的理解";
      ''';

      final clickRes = await engine.executeCode('js:$lazyCode');
      print('\n[步骤 2] 执行结果: ${clickRes.map((e) => e.title).toList()}');
      expect(refreshTriggered, isTrue);
      expect(clickRes.isNotEmpty, isTrue);
      expect(clickRes.first.title, contains('toast://感谢您的理解'));
      await Future.delayed(const Duration(milliseconds: 150));
    });

    test('步骤 3: 记录同意状态后进入第二页聚合搜索 (require sou)', () async {
      if (rule == null) {
        print('跳过测试: 本地未找到 hiker_54.db (ID: 1760) 规则');
        return;
      }
      await AppDatabase.instance.putVar('${rule!.title}@first', rule!.version);
      final engine = HikerJsEngine(rule: rule!);
      await engine.initSandbox(currentUrl: rule!.url, page: 1);

      final items = await engine.executeHome();
      print('\n[步骤 3] 通关后搜索主页产出条目数: ${items.length}');
      for (int i = 0; i < items.length && i < 10; i++) {
        print('  [$i] ${items[i].colType.code} | ${items[i].title} | ${items[i].url}');
      }

      expect(items.isNotEmpty, isTrue);
      final allTitles = items.map((e) => e.title).join(' ');
      expect(allTitles.contains('使用前须知'), isFalse, reason: '通过第一页后不应再展示使用前须知');
      await Future.delayed(const Duration(milliseconds: 150));
    });

    test('步骤 4: 轻云听书 storage0 与 storage 全局对象契约安全调用', () async {
      final dummyRule = HikerRule(id: '999', title: '轻云听书', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url, page: 1);

      final testCode = '''
        storage0.putMyVar('k1', 'v1');
        var r1 = storage0.getMyVar('k1');
        storage.setItem('k2', 'v2');
        var r2 = storage.getItem('k2');
        setResult([{ title: r1 + ' | ' + r2, col_type: 'text_1' }]);
      ''';
      final res = await engine.executeCode('js:$testCode');
      expect(res.isNotEmpty, isTrue);
      expect(res.first.title, contains('v1 | v2'));
      await Future.delayed(const Duration(milliseconds: 150));
    });
  });
}
