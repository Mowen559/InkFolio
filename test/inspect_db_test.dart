import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  test('查看 Debug 数据库中的所有规则 (若本地库存在)', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final candidates = [
      r'D:\deepcloud\deepcloud\deepcloud-mobile\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      r'd:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      '.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
      'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
    ];
    String? dbPath;
    for (final p in candidates) {
      if (File(p).existsSync()) {
        dbPath = p;
        break;
      }
    }
    if (dbPath == null) {
      print('DB not found, skipping inspection.');
      return;
    }
    try {
      final db = await openDatabase(dbPath, readOnly: true);
      final rows = await db.query('hk_rules');
      print('TOTAL RULES: ${rows.length}');
      for (final r in rows) {
        final rule = HikerRule.fromMap(r);
        print('RULE: id=${rule.id}, title=${rule.title}, author=${rule.author}, url=${rule.url}');
      }
      await db.close();
    } catch (e) {
      print('无法读取规则表: $e');
    }
  });
}
