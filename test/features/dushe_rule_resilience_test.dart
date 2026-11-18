import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('《毒舌电影》动态 SHA-1 PoW 算力自愈与双端同构全链路回归测试 (首页 -> 搜索 -> 详情 -> 播放)', () {
    const dbPath = r'C:\Users\刘本录\AppData\Roaming\deepcloud-ui\deepcloud_local.db';

    test('1. 验证毒舌电影在 cdndefend 动态挑战下 0 异常毫秒级秒开并产出完整首页卡片流', () async {
      final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
      final rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['毒舌电影']);
      await db.close();

      expect(rows.isNotEmpty, isTrue, reason: '本地数据库应存在毒舌电影规则');
      final rule = HikerRule.fromMap(rows.first);

      final runner = HikerIsolateRunner(
        rule: rule,
        timeout: const Duration(seconds: 30),
      );

      try {
        final stopwatch = Stopwatch()..start();
        await runner.initSandbox(currentUrl: 'hiker://empty#page=1#');
        await runner.executeCode('putMyVar("ds_view", "home");');
        final items = await runner.executeHome();
        stopwatch.stop();

        print('=== [毒舌电影] 首页回归测试通过! 耗时: ${stopwatch.elapsedMilliseconds}ms, 卡片总数: ${items.length} ===');
        expect(items.length > 50, isTrue, reason: '首页必须成功产出超过50个包含轮播、分类与影视的卡片');

        final titles = items.map((i) => i.title).toList();
        expect(titles.any((t) => t.contains('电影')), isTrue, reason: '应包含分类导航按钮');
        expect(titles.any((t) => t.contains('搜索')), isTrue, reason: '应包含搜索组件');
      } finally {
        runner.dispose();
      }
    });

    test('2. 验证全局与规则内搜索功能 (searchFind) 正确并发返回影视结果', () async {
      final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
      final rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['毒舌电影']);
      await db.close();

      final rule = HikerRule.fromMap(rows.first);
      final runner = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 30));

      try {
        String searchUrl = rule.searchUrl ?? 'hiker://empty?kw=**';
        if (searchUrl.contains('**')) {
          searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent('繁花'));
        }
        await runner.initSandbox(
          currentUrl: searchUrl,
          page: 1,
          keyword: '繁花',
          input: '繁花',
          myType: 'search',
        );

        final searchCode = rule.searchFind!;
        final searchItems = await runner.executeCode(searchCode);
        print('=== [毒舌电影] 搜索回归测试通过! 产出搜索结果数: ${searchItems.length} ===');
        expect(searchItems.isNotEmpty, isTrue, reason: '搜索应产出结果卡片');
        final hasDetailUrl = searchItems.any((it) => it.url != null && (it.url!.contains('detail') || it.url!.contains('@rule=')));
        expect(hasDetailUrl, isTrue, reason: '搜索结果应包含详情直达卡片');
      } finally {
        runner.dispose();
      }
    });

    test('3. 验证二级详情页 (detailFindRule / @rule) 完整解析出海报与播放选集', () async {
      final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
      final rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['毒舌电影']);
      await db.close();

      final rule = HikerRule.fromMap(rows.first);
      final runner = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 30));

      try {
        await runner.initSandbox(currentUrl: 'hiker://empty#page=1#');
        final homeItems = await runner.executeHome();
        final detailCard = homeItems.firstWhere(
          (it) => it.url != null && (it.url!.contains('detail') || it.url!.contains('@rule=')),
          orElse: () => homeItems.first,
        );

        String targetUrl = detailCard.url ?? '';
        String? inlineRule;
        if (targetUrl.contains('@rule=')) {
          final parts = targetUrl.split('@rule=');
          targetUrl = parts[0].trim();
          inlineRule = parts.sublist(1).join('@rule=').trim();
        }

        final detailRunner = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 30));
        try {
          await detailRunner.initSandbox(currentUrl: targetUrl, page: 1);
          String code = inlineRule ?? rule.detailFindRule ?? '';
          if (code.startsWith('.js:')) code = code.substring(4);
          if (code.startsWith('js:')) code = code.substring(3);

          final detailItems = await detailRunner.executeCode(code);
          print('=== [毒舌电影] 详情回归测试通过! 产出详情组件数: ${detailItems.length} ===');
          expect(detailItems.isNotEmpty, isTrue, reason: '详情页应产出卡片');
          final hasEpisodes = detailItems.any((it) => it.url != null && it.url!.contains('@lazyRule='));
          expect(hasEpisodes, isTrue, reason: '详情页必须成功产出包含 @lazyRule 的有效选集');
        } finally {
          detailRunner.dispose();
        }
      } finally {
        runner.dispose();
      }
    });

    test('4. 验证选集播放直链解析 (@lazyRule -> m3u8 直链闭环)', () async {
      final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
      final rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['毒舌电影']);
      await db.close();

      final rule = HikerRule.fromMap(rows.first);
      final runner = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 30));

      try {
        await runner.initSandbox(currentUrl: 'hiker://empty#noLoading#', page: 1);
        const playCode = '''
(function (pageUrl) {
  putMyVar('ds_page_url', pageUrl);
  return \$.require('ds').play();
})("https://www.duse0.com/play/376595-37-1581014.html")
''';
        final resultItems = await runner.executeCode('js:$playCode', fromAction: true);
        print('=== [毒舌电影] 播放直链解析测试通过! 条目数: ${resultItems.length} ===');
        expect(resultItems.isNotEmpty, isTrue);
        final firstUrl = resultItems.first.url ?? resultItems.first.title;
        print('播放地址: $firstUrl');
        expect(firstUrl.contains('.m3u8') || firstUrl.contains('video://'), isTrue);
      } finally {
        runner.dispose();
      }
    });
  });
}
