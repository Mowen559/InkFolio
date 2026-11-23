import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('歌词适配 真实规则全链路求值无 TypeError 错误测试', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final dbPath = 'D:\\deepcloud\\deepcloud\\deepcloud-client\\build\\windows\\x64\\runner\\Debug\\.dart_tool\\sqflite_common_ffi\\databases\\deepcloud_mobile.db';
    final db = await openDatabase(dbPath);

    final List<Map<String, dynamic>> rules = await db.query(
      'hk_rules',
      where: 'title = ?',
      whereArgs: ['歌词适配'],
    );
    final ruleMap = rules.first;
    final rule = HikerRule.fromMap(ruleMap);

    final jsEngine = HikerJsEngine(
      rule: rule,
    );

    // 预热沙箱环境 (不进行任何外部手动补丁注入，验证微内核原生表现)
    await jsEngine.initSandbox(
      currentUrl: 'hiker://empty?p=1',
      page: 1,
    );

    final res = await jsEngine.executeHome();
    print('歌词适配 home 规则执行完毕，成功解析条目数: ${res.length}');
    expect(res.isNotEmpty, isTrue);

    await db.close();
  });
}
