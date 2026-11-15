import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  test('查看 Debug 数据库中的所有规则', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dbPath = File(r'D:\deepcloud\deepcloud\deepcloud-mobile\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db').existsSync()
        ? r'D:\deepcloud\deepcloud\deepcloud-mobile\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db'
        : r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    if (!File(dbPath).existsSync()) {
      print('DB not found: $dbPath');
      return;
    }
    final db = await openDatabase(dbPath);
    final rows = await db.query('hk_rules');
    print('TOTAL RULES: ${rows.length}');
    for (final r in rows) {
      final rule = HikerRule.fromMap(r);
      print('RULE: id=${rule.id}, title=${rule.title}, author=${rule.author}, url=${rule.url}');
      print('  col_type=${rule.colType}, className=${rule.className}, classUrl=${rule.classUrl}');
      print('  find_rule length: ${rule.findRule?.length}');
      print('  find_rule preview:\n${rule.findRule?.substring(0, rule.findRule!.length > 400 ? 400 : rule.findRule!.length)}');
    }
    await db.close();
  });
}
