import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('云盘君真正无 first 时的免责条款行为验证', () async {
    final file = File(r'C:\Users\刘本录\.gemini\antigravity\brain\13438eac-06ce-4b37-8bc5-feaf3da929b4\scratch\yunpan.json');
    if (!file.existsSync()) {
      print('yunpan.json not found');
      return;
    }
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'],
      title: jsonMap['title'],
      url: jsonMap['url'],
      version: '183',
      findRule: jsonMap['find_rule'],
      pages: jsonEncode(jsonMap['pages']),
    );

    // 强行清理数据库中该规则的 first 变量
    await AppDatabase.instance.clearVar('${rule.title}@first');
    await AppDatabase.instance.clearVar('first');

    final engine = HikerJsEngine(rule: rule);

    print('1. 初始化沙箱 (彻底无 first)...');
    await engine.initSandbox(
      currentUrl: 'hiker://empty##fypage',
      page: 1,
    );

    print('2. 执行 find_rule...');
    final items = await engine.executeCode(rule.findRule!);
    print('Items count: ${items.length}');
    for (final it in items) {
      print('Item: [${it.colType}] title="${it.title}" -> url="${it.url}"');
    }

    engine.dispose();
  });
}
