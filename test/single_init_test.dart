import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;
  });

  test('逐行内联执行 initSandbox 并执行 executeHome', () async {
    final rawJson = File('test_rule_1760.json').readAsStringSync();
    final Map<String, dynamic> row = jsonDecode(rawJson);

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

    print('P1: 写入同意状态');
    await AppDatabase.instance.putVar('${rule.title}@first', rule.version);

    print('P2: 实例化 HikerJsEngine');
    final engine = HikerJsEngine(rule: rule);

    print('P3: 执行 getVarsByPrefix');
    final preloadedVars = await AppDatabase.instance.getVarsByPrefix('${rule.title}@');
    print('P3 完成: vars = $preloadedVars');

    print('P4: micro-kernel');
    engine.jsRuntime.evaluate('''
      var global = (typeof globalThis !== 'undefined') ? globalThis : this;
      var window = global;
      global.global = global;
      global.window = global;
    ''');
    print('P4 完成');

    print('P6: 直接调用 engine.initSandbox...');
    await engine.initSandbox(currentUrl: rule.url, page: 1);
    print('P6 完成！');

    print('P7: 开始调用 executeHome()...');
    final sw = Stopwatch()..start();
    final items = await engine.executeHome();
    sw.stop();
    print('P7 完成！耗时: ${sw.elapsedMilliseconds}ms, 产出条目数: ${items.length}');
    for (int i = 0; i < items.length && i < 15; i++) {
      print('  [$i] ${items[i].colType.code} | ${items[i].title} | ${items[i].url}');
    }

    expect(items.isNotEmpty, isTrue);
    final allTitles = items.map((e) => e.title).join(' ');
    expect(allTitles.contains('使用前须知'), isFalse, reason: '通过第一页后不应再展示使用前须知');
  });
}
