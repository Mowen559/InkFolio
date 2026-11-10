import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('真实《鸡语2》跨端沙箱执行与海阔闭包解析回归测试', () async {
    const dbPath = r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    final db = await databaseFactory.openDatabase(dbPath);

    final List<Map<String, dynamic>> rows = await db.query(
      'hk_rules',
      where: 'title = ?',
      whereArgs: ['鸡语2'],
    );
    await db.close();

    expect(rows.isNotEmpty, isTrue, reason: '数据库中必须存在鸡语2真实规则');
    final row = rows.first;
    final rule = HikerRule.fromMap(row);
    print('RULE findRule: ${rule.findRule}');
    print('RULE pages: ${rule.pages}');
    final engine = HikerJsEngine(rule: rule);

    await engine.initSandbox(currentUrl: rule.url);

    // 1. 验证 getHome 内置 API
    final homeCheck = engine.jsRuntime.evaluate("getHome('https://api7.gljlw.com/miyu/')");
    expect(homeCheck.stringResult, 'https://api7.gljlw.com');

    // 2. 验证 $.require 模块加载与函数闭包导出
    final reqCheck = engine.jsRuntime.evaluate(r"typeof $.require('hiker://page/u')");
    expect(reqCheck.stringResult, 'function');

    // 3. 执行 executeHome 全链路
    final items = await engine.executeHome();
    expect(items.isNotEmpty, isTrue);
    expect(items.first.title.contains('异常'), isFalse);
    expect(items.first.colType, ArticleColType.x5WebviewSingle);
    expect(items.first.url, 'https://api7.gljlw.com/miyu/');
    expect(items.first.extra, isNotNull);
    expect(items.first.extra!['urlInterceptor'], isNotNull);

    engine.dispose();
  });
}
