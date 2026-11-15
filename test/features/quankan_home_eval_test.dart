import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('全看网首页沙箱执行诊断测试', () async {
    final file = File('test/quankan_rule.json');
    if (!file.existsSync()) {
      print('test/quankan_rule.json 不存在');
      return;
    }

    final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final rule = HikerRule.fromJson(rawJson);
    print('Loaded rule: title=${rule.title}, url=${rule.url}, findRule=${rule.findRule}');
    print('pages is null? ${rule.pages == null}');

    final engine = HikerJsEngine(rule: rule);
    engine.onInitialResult = (items) {
      print('[onInitialResult] count=${items.length}');
      for (final it in items.take(5)) {
        print('  - ${it.title} | ${it.url} | ${it.colType}');
      }
    };
    engine.onUiAction = (action) {
      print('[onUiAction] action=${action.action}');
    };

    try {
      print('Calling initSandbox...');
      await engine.initSandbox(
        currentUrl: rule.url,
        page: 1,
        input: rule.url,
      );
      print('initSandbox completed successfully!');

      print('Calling executeHome...');
      final items = await engine.executeHome();
      print('executeHome completed, items count: ${items.length}');
      for (final it in items.take(10)) {
        print('  - [${it.colType}] ${it.title} -> ${it.url}');
      }
    } catch (e, st) {
      print('Caught error: $e\n$st');
    } finally {
      engine.dispose();
    }
  });
}
