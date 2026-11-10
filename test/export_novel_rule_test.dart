import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('导出小说V1完整find_rule', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    const dbPath = r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    final db = await openDatabase(dbPath);
    final rows = await db.query('hk_rules', where: "title = '小说V1'");
    if (rows.isNotEmpty) {
      final findRule = rows.first['find_rule'] as String;
      File('scratch_novel_v1.js').writeAsStringSync(findRule);
      print('Written to scratch_novel_v1.js, length: ${findRule.length}');
    }
    await db.close();
  });
}
