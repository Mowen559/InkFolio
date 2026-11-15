import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('枫叶影院首页排版与板块布局对齐原生海阔视界规范测试', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = AppDatabase.instance;
    final rule = await db.getRuleByTitle('枫叶影院');
    expect(rule, isNotNull);

    final engine = HikerJsEngine(rule: rule!);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode(rule.findRule!);
    expect(items.isNotEmpty, isTrue);

    // 1. 顶部必须为紧凑胶囊横向滚动分类按钮
    expect(items[0].colType, equals(ArticleColType.scrollButton));
    expect(items[0].title, contains('首页'));

    // 2. 紧接着必须为搜索输入框
    final searchItem = items.firstWhere((it) => it.colType == ArticleColType.input);
    expect(searchItem.title, contains('搜索'));

    // 3. 必须包含板块标题与 3 列竖版海报卡片 (movie_3)
    final sectionTitles = items.where((it) => it.colType == ArticleColType.text1 && it.title.startsWith('▍')).toList();
    expect(sectionTitles.isNotEmpty, isTrue);

    final movieCards = items.where((it) => it.colType == ArticleColType.movie3).toList();
    expect(movieCards.length, greaterThanOrEqualTo(10));

    engine.dispose();
  });
}
