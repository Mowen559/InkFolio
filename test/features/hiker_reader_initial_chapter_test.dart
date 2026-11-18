import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/comic_reader_page.dart';
import 'package:deepcloud_mobile/presentation/pages/novel_reader_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late Database db;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('hiker-readers-');
    AppDatabase.ensureFfiInitialized();
    await databaseFactory.setDatabasesPath(directory.path);
    db = await AppDatabase.instance.database;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => directory.path,
    );
  });

  tearDownAll(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
    await directory.delete(recursive: true);
  });

  Future<void> openReader(
      WidgetTester tester, Widget reader, bool Function() loaded) async {
    await tester.pumpWidget(MaterialApp(home: reader));
    final elapsed = Stopwatch()..start();
    while (!loaded() && elapsed.elapsed < const Duration(seconds: 30)) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(loaded(), isTrue, reason: 'Selected chapter parse should finish');
    await tester.pump();
  }

  testWidgets(
      'Readers load the selected novel chapter and comic episode on open',
      (tester) async {
    final rule = HikerRule(
      id: 'novel-initial',
      title: '小说测试',
      url: 'hiker://empty',
    );
    await openReader(
        tester,
        NovelReaderPage(
          bookTitle: '样例小说',
          chapterTitle: '第二章',
          initialContent: '摘要占位',
          initialChapterIndex: 1,
          rule: rule,
          chapters: const [
            {'title': '第一章', 'url': 'hiker://empty'},
            {
              'title': '第二章',
              'url': 'hiker://empty#readTheme#@rule=js:'
                  'setResult([{col_type:"rich_text",title:"正文 " + MY_PARAMS.name}]);',
              'extra': {'name': '第二章'},
            },
          ],
        ),
        () => find
            .byWidgetPredicate(
                (widget) => widget is SelectableText && widget.data == '正文 第二章')
            .evaluate()
            .isNotEmpty);

    expect(
        find.byWidgetPredicate(
            (widget) => widget is SelectableText && widget.data == '正文 第二章'),
        findsWidgets);
    expect(
        find.byWidgetPredicate(
            (widget) => widget is SelectableText && widget.data == '摘要占位'),
        findsNothing);

    final comicRule = HikerRule(
      id: 'comic-initial',
      title: '漫画测试',
      url: 'hiker://empty',
    );
    await openReader(
        tester,
        ComicReaderPage(
          comicTitle: '样例漫画',
          episodeTitle: '第二话',
          images: const [],
          initialEpisodeIndex: 1,
          rule: comicRule,
          episodes: const [
            {'title': '第一话', 'url': 'pics://https://media.test/first.png'},
            {
              'title': '第二话',
              'url': 'hiker://empty@lazyRule=.js:'
                  'return "pics://https://media.test/selected.png";',
            },
          ],
        ),
        () => find
            .byWidgetPredicate((widget) =>
                widget is CachedNetworkImage &&
                widget.imageUrl == 'https://media.test/selected.png')
            .evaluate()
            .isNotEmpty);

    expect(
        find.byWidgetPredicate((widget) =>
            widget is CachedNetworkImage &&
            widget.imageUrl == 'https://media.test/selected.png'),
        findsOneWidget);

    // Sandbox initialization also starts a best-effort vault sync. Advance
    // fake time so its Dio timeout timer cannot leak past this widget test.
    await tester.pump(const Duration(minutes: 2));
  });
}
