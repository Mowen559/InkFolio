import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('1. 验证 SQLite 老版本缺字段自动补全自愈 (彻底解决 no column named type 异常)', () async {
    final testDbPath = inMemoryDatabasePath;
    final db = await databaseFactory.openDatabase(testDbPath);
    AppDatabase.instance.setDatabaseForTesting(db);

    // 模拟旧版本数据库：故意创建一个完全没有 type、class_name 等字段的表
    await db.execute('''
      CREATE TABLE hk_rules (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL UNIQUE,
        author TEXT,
        version TEXT,
        url TEXT,
        find_rule TEXT,
        create_time INTEGER
      )
    ''');

    // 此时往表里插入包含 type 的完整规则必然报错
    final testRule = HikerRule(
      id: 'test_rule_1',
      title: '测试自愈规则',
      author: 'Tester',
      version: '1.0',
      url: 'hiker://empty',
      type: 'tool',
      className: '测试分类',
      classUrl: 'test',
      findRule: 'var d = []; setResult(d);',
    );

    // 调用 insertOrUpdateRule (会自动探测并补全缺失列)
    await AppDatabase.instance.insertOrUpdateRule(testRule);

    // 验证是否已成功补齐列并持久化
    final list = await AppDatabase.instance.getAllRules();
    expect(list.any((r) => r.title == '测试自愈规则'), isTrue);
    final saved = list.firstWhere((r) => r.title == '测试自愈规则');
    expect(saved.type, 'tool');
    expect(saved.className, '测试分类');

    await db.close();
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  test('2. 真实《鸡语2》跨端沙箱执行与海阔闭包解析回归测试', () async {
    final electronDbPath = Platform.environment['HIKER_ELECTRON_DB'];
    final candidates = [
      if (electronDbPath != null) electronDbPath,
      r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      r'd:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
      '.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
    ];
    String? dbPath;
    for (final p in candidates) {
      if (File(p).existsSync()) {
        dbPath = p;
        break;
      }
    }
    if (electronDbPath != null) expect(dbPath, electronDbPath);
    if (dbPath == null) {
      print('跳过测试: 本地未找到 deepcloud_mobile.db 数据库');
      return;
    }

    List<Map<String, dynamic>> rows = [];
    try {
      final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
      rows = await db.query(
        'hk_rules',
        where: 'title = ?',
        whereArgs: ['鸡语2'],
      );
      await db.close();
    } catch (e) {
      if (electronDbPath != null) rethrow;
      print('跳过测试: 无法读取本地数据库 ($e)');
      return;
    }

    if (electronDbPath != null) expect(rows, isNotEmpty);
    if (rows.isEmpty) {
      print('跳过测试: 数据库中不存在鸡语2真实规则');
      return;
    }
    final row = rows.first;
    final rule = electronDbPath == null ? HikerRule.fromMap(row) : HikerRule.fromJson(row);
    final engine = HikerJsEngine(rule: rule);

    await engine.initSandbox(currentUrl: rule.url);

    // 1. 验证 getHome 内置 API
    final homeCheck = engine.jsRuntime.evaluate("getHome('https://api7.gljlw.com/miyu/')");
    expect(homeCheck.stringResult, 'https://api7.gljlw.com');

    // 2. 验证 $.require 模块加载与函数闭包导出
    final reqCheck = engine.jsRuntime.evaluate(r"typeof $.require('hiker://page/u')");
    expect(reqCheck.stringResult, 'function');

    // 3. 验证 $$$() 作为可调用函数返回 builder 及 lazyRule 链式调用 (绝不报 not a function)
    final dollarCallCheck = engine.jsRuntime.evaluate(r"typeof $$$().lazyRule");
    expect(dollarCallCheck.stringResult, 'function');

    final dollarChainCheck = engine.jsRuntime.evaluate(r"""
      (function() {
        var r = $$$().lazyRule((t) => { setPageTitle(t); }, '测试网页');
        return r.toString();
      })()
    """);
    expect(dollarChainCheck.stringResult.contains('@lazyRule='), isTrue);

    // 4. 验证 confirm 全局函数存在且可安全执行
    final confirmCheck = engine.jsRuntime.evaluate(r"""
      (function() {
        var called = false;
        confirm({
          title: '提示',
          content: '测试内容',
          confirm: function() { called = true; }
        });
        return called;
      })()
    """);
    expect(confirmCheck.stringResult, 'true');

    // 5. 执行 executeHome 全链路
    final items = await engine.executeHome();
    expect(items.isNotEmpty, isTrue);
    expect(items.first.title.contains('异常'), isFalse);
    expect(items.first.colType, ArticleColType.x5WebviewSingle);
    expect(items.first.url, 'https://api7.gljlw.com/miyu/');
    expect(items.first.extra, isNotNull);
    expect(items.first.extra!['urlInterceptor'], isNotNull);

    // 6. 执行二级页面 ysfx 脚本 (验证从子页面提取并在详情/子页面内执行)
    final ysfxEngine = HikerJsEngine(rule: rule);
    await ysfxEngine.initSandbox(
      currentUrl: 'hiker://page/ysfx?rule=鸡语2&r=鸡语2##https://api7.gljlw.com/miyu/',
    );
    final ysfxRule = ysfxEngine.getSubPageRule('ysfx');
    expect(ysfxRule, isNotNull);
    final ysfxItems = await ysfxEngine.executeCode(ysfxRule!);
    expect(ysfxItems.isNotEmpty, isTrue);
    expect(ysfxItems.first.title.contains('异常'), isFalse);
    expect(ysfxItems.first.colType, ArticleColType.x5WebviewSingle);
    ysfxEngine.dispose();

    engine.dispose();
  });
}
