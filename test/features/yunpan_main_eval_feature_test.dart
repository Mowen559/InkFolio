import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('测试修正 exports 判定逻辑后，云盘君.简的执行情况', () async {
    final file = File('test/yunpan_dump.json');
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'].toString(),
      title: jsonMap['title'],
      url: jsonMap['url'] ?? 'hiker://empty',
      version: jsonMap['version']?.toString() ?? '183',
      findRule: jsonMap['find_rule'],
      preRule: jsonMap['pre_rule'],
      pages: jsonMap['pages'],
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty##fypage', page: 1);

    // 执行 $.require("Main")
    final items = await engine.executeCode(r'$.require("Main");');
    print('执行结果 items 数量: ${items.length}');
    expect(items, isNotNull);
    // 不应出现 TypeError: not a function at setRuleItem
    for (final it in items) {
      print('Item: ${it.title} | ${it.colType}');
      expect(it.title.contains('TypeError: not a function'), isFalse, reason: '不应包含 TypeError 异常');
    }
  });
}

