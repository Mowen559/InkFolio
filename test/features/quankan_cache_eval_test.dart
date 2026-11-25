import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('全看网缓存读取与条目过滤测试', () async {
    const dbPath = 'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db';
    if (!await File(dbPath).exists()) return;
    final db = await openDatabase(dbPath, readOnly: true);
    final tables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='hk_rule_cache'");
    if (tables.isEmpty) {
      await db.close();
      return;
    }
    final res = await db.query(
      'hk_rule_cache',
      where: 'cache_key = ?',
      whereArgs: ['comic:rule-0-ai_'],
    );
    print('Cache query result count: ${res.length}');
    expect(res.isNotEmpty, isTrue);

    final rawJson = res.first['items_json'] as String;
    final list = jsonDecode(rawJson) as List;
    print('Raw items count: ${list.length}');

    final items = list.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
    print('Parsed RuleItems count: ${items.length}');

    // 运行 home_page.dart 中 1597-1611 行一模一样的过滤逻辑
    final displayItems = items.where((it) {
      final hasTitle = it.title.trim().isNotEmpty && it.title.trim() != 'null';
      final hasDesc = it.desc != null && it.desc!.trim().isNotEmpty;
      final hasImg = it.img != null && it.img!.trim().isNotEmpty && !it.img!.startsWith('hiker://images/null');
      final isLayout = it.colType == ArticleColType.line ||
          it.colType == ArticleColType.lineBlank ||
          it.colType == ArticleColType.blankBlock;
      final isInput = it.colType == ArticleColType.input;
      final isWebview = it.colType == ArticleColType.x5WebviewSingle;

      if (isLayout || isInput || isWebview) return true;
      return hasTitle || hasDesc || hasImg;
    }).toList();

    print('displayItems count: ${displayItems.length}');
    expect(displayItems.isNotEmpty, isTrue);
    await db.close();
  });
}
