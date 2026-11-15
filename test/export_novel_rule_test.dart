import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('导出小说V1完整find_rule (本地Debug库存在时)', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final candidates = [
      r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      r'd:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
      'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
    ];
    String? foundPath;
    for (final p in candidates) {
      if (File(p).existsSync()) {
        foundPath = p;
        break;
      }
    }
    if (foundPath == null) {
      print('跳过测试: 本地未找到 deepcloud_mobile.db 数据库');
      return;
    }
    try {
      final db = await openDatabase(foundPath, readOnly: true);
      final rows = await db.query('hk_rules', where: "title = '小说V1'");
      if (rows.isNotEmpty) {
        final findRule = rows.first['find_rule'] as String;
        File('scratch_novel_v1.js').writeAsStringSync(findRule);
        print('Written to scratch_novel_v1.js, length: ${findRule.length}');
      }
      await db.close();
    } catch (e) {
      print('跳过读取: $e');
    }
  });
}
