import 'package:flutter_js/flutter_js.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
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

Future<Map<String, dynamic>?> _queryRuleById(int id) async {
  final dbPath = _findHikerDbPath();
  if (dbPath == null) return null;
  try {
    final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
    final List<Map<String, dynamic>> rows = await db.query(
      'articlelistrule',
      where: 'id = ?',
      whereArgs: [id],
    );
    await db.close();
    if (rows.isEmpty) return null;
    return rows.first;
  } catch (e) {
    print('无法读取规则数据库 $dbPath: $e');
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('测试 flutter_js runtime 基础求值', () {
    final rt = getJavascriptRuntime();
    final res = rt.evaluate('1 + 2 + 3');
    print('flutter_js test result: isError=' + res.isError.toString() + ', raw=' + res.rawResult.toString() + ', str=' + res.stringResult.toString());
    rt.dispose();
  });

  test('测试吾爱破解 (ID: 73) hiker://page/ 拦截与子模块加载', () async {
    final row = await _queryRuleById(73);
    if (row == null) {
      print('跳过测试: 本地未找到 hiker_54.db 规则数据库或未包含 ID 73 规则');
      return;
    }
    print('\nLoaded rule: ${row['title']} (URL: ${row['url']})');

    final rule = HikerRule(
      id: row['id'].toString(),
      title: row['title'].toString(),
      author: row['author']?.toString() ?? '',
      version: row['version']?.toString() ?? '1.0.0',
      url: row['url']?.toString() ?? '',
      findRule: row['find_rule']?.toString(),
      pages: row['pages']?.toString(),
      className: row['class_name']?.toString(),
      classUrl: row['class_url']?.toString(),
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    print('开始执行吾爱破解 find_rule...');
    final items = await engine.executeHome();

    print('【测试结果】吾爱破解解析产出条目数: ${items.length}');
    for (int i = 0; i < items.length; i++) {
      print('  [$i] 样式: ${items[i].colType.code} | 链接: ${items[i].url} | 描述: ${items[i].desc}');
    }

    engine.dispose();
    expect(items.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(seconds: 25)));

  test('测试 AI识片 (ID: 100) 动态表单交互与卡片生成', () async {
    final row = await _queryRuleById(100);
    if (row == null) {
      print('跳过测试: 本地未找到 hiker_54.db 规则数据库或未包含 ID 100 规则');
      return;
    }
    print('\nLoaded rule: ${row['title']} (URL: ${row['url']})');

    final rule = HikerRule(
      id: row['id'].toString(),
      title: row['title'].toString(),
      author: row['author']?.toString() ?? '',
      version: row['version']?.toString() ?? '1.0.0',
      url: row['url']?.toString() ?? '',
      findRule: row['find_rule']?.toString(),
      pages: row['pages']?.toString(),
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    print('开始执行 AI识片 find_rule...');
    final items = await engine.executeHome();

    print('【测试结果】AI识片解析产出条目数: ${items.length}');
    for (int i = 0; i < items.length; i++) {
      print('  [$i] 标题: ${items[i].title} | 样式: ${items[i].colType.code} | 描述: ${items[i].desc}');
    }

    engine.dispose();
    expect(items.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(seconds: 25)));

  test('测试 虎年专属 (ID: 154) 单WebView直出', () async {
    final row = await _queryRuleById(154);
    if (row == null) {
      print('跳过测试: 本地未找到 hiker_54.db 规则数据库或未包含 ID 154 规则');
      return;
    }
    print('\nLoaded rule: ${row['title']} (URL: ${row['url']})');

    final rule = HikerRule(
      id: row['id'].toString(),
      title: row['title'].toString(),
      author: row['author']?.toString() ?? '',
      version: row['version']?.toString() ?? '1.0.0',
      url: row['url']?.toString() ?? '',
      findRule: row['find_rule']?.toString(),
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final items = await engine.executeHome();
    print('【测试结果】虎年专属解析产出条目数: ${items.length}');
    for (int i = 0; i < items.length; i++) {
      print('  [$i] 样式: ${items[i].colType.code} | 链接: ${items[i].url}');
    }

    engine.dispose();
    expect(items.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(seconds: 25)));

  test('测试 菜鸟教程𝔥 (ID: 318) 真实联网与DOM数组解析', () async {
    final row = await _queryRuleById(318);
    if (row == null) {
      print('跳过测试: 本地未找到 hiker_54.db 规则数据库或未包含 ID 318 规则');
      return;
    }
    print('\nLoaded rule: ' + row['title'].toString() + ' (URL: ' + row['url'].toString() + ')');

    final rule = HikerRule(
      id: row['id'].toString(),
      title: row['title'].toString(),
      author: row['author']?.toString() ?? '',
      version: row['version']?.toString() ?? '1.0.0',
      url: row['url']?.toString() ?? '',
      findRule: row['find_rule']?.toString(),
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final items = await engine.executeHome();
    print('【测试结果】菜鸟教程解析产出条目数: ' + items.length.toString());
    for (int i = 0; i < (items.length > 5 ? 5 : items.length); i++) {
      print('  [' + i.toString() + '] 标题: ' + items[i].title + ' | 样式: ' + items[i].colType.code + ' | 链接: ' + (items[i].url ?? ''));
    }

    engine.dispose();
    expect(items.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(seconds: 25)));

  test('测试 博客园 (ID: 295) 海阔复合分号选择器规则解析', () async {
    final row = await _queryRuleById(295);
    if (row == null) {
      print('跳过测试: 本地未找到 hiker_54.db 规则数据库或未包含 ID 295 规则');
      return;
    }
    print('\nLoaded rule: ' + row['title'].toString() + ' (URL: ' + row['url'].toString() + ')');

    final rule = HikerRule(
      id: row['id'].toString(),
      title: row['title'].toString(),
      author: row['author']?.toString() ?? '',
      version: row['version']?.toString() ?? '1.0.0',
      url: row['url']?.toString() ?? '',
      findRule: row['find_rule']?.toString(),
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final items = await engine.executeHome();
    print('【测试结果】博客园复合选择器产出条目数: ' + items.length.toString());
    for (int i = 0; i < (items.length > 5 ? 5 : items.length); i++) {
      print('  [' + i.toString() + '] 标题: ' + items[i].title + ' | 描述: ' + (items[i].desc ?? '') + ' | 链接: ' + (items[i].url ?? ''));
    }

    engine.dispose();
    expect(items.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(seconds: 25)));
}
