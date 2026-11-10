import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('测试进入 sou 页面并定位卡点', () async {
    print('[Step 1] openDatabase...');
    final dbPath = r'D:\deepcloud\backend\engine-service\hikerV8.66(1)\hiker_54.db';
    final db = await databaseFactory.openDatabase(dbPath);

    final List<Map<String, dynamic>> rows = await db.query(
      'articlelistrule',
      where: 'id = ?',
      whereArgs: [1760],
    );
    await db.close();
    print('[Step 2] query done, rows: ${rows.length}');

    final row = rows.first;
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

    print('[Step 3] putVar...');
    await AppDatabase.instance.putVar('${rule.title}@first', rule.version);

    print('[Step 4] new HikerJsEngine...');
    final engine = HikerJsEngine(rule: rule);

    print('[Step 5] initSandbox...');
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    print('[Step 6] executeCode require sou...');
    final res = await engine.executeCode('js:\$.require("sou");');
    print('[Step 7] require sou done, res length: ${res.length}');
  });
}
