import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_search_history_store.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_modern_search_box.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('DslSearchHistoryStore scopes, deduplicates, and clears history per appId', () async {
    await DslSearchHistoryStore.record('zhenyin-music', '晴天');
    await DslSearchHistoryStore.record('zhenyin-music', '倒放的一生');
    await DslSearchHistoryStore.record('zhenyin-music', '晴天');
    await DslSearchHistoryStore.record('other-app', '狂飙');

    expect(await DslSearchHistoryStore.load('zhenyin-music'), ['晴天', '倒放的一生']);
    expect(await DslSearchHistoryStore.load('other-app'), ['狂飙']);

    await DslSearchHistoryStore.clear('zhenyin-music');
    expect(await DslSearchHistoryStore.load('zhenyin-music'), isEmpty);
    expect(await DslSearchHistoryStore.load('other-app'), ['狂飙']);
  });

  test('DslExpressionAndExtractors supports default pipe for category badges', () {
    final extracted = DslExpressionAndExtractors.runJsonExtract(
      {
        'items': [
          {'HintInfo': '倒放的一生'},
        ],
      },
      {
        'root': r'$.items[*]',
        'fields': {
          'title': 'HintInfo | trim',
          'badge': "_ | default('单曲')",
        },
      },
    );
    expect(extracted, [
      {'title': '倒放的一生', 'badge': '单曲'},
    ]);
  });

  testWidgets('DslModernSearchBox shows history/hot on focus and debounced suggestions on input', (tester) async {
    DslSearchHistoryStore.testMemoryStore = {};
    addTearDown(() => DslSearchHistoryStore.testMemoryStore = null);
    await DslSearchHistoryStore.record('zhenyin-music', '七里香');
    final submitted = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: DslModernSearchBox(
              initialText: '',
              placeholder: '搜索歌曲...',
              appId: 'zhenyin-music',
              showHistory: true,
              suggestPipeline: 'searchSuggest',
              hotSearchPipeline: 'fetchHotSearch',
              onQueryPipeline: (pipeline, {extraState}) async {
                if (pipeline == 'fetchHotSearch') {
                  return [
                    {'title': '我不难过'},
                    {'title': '慌啥子嘛'},
                  ];
                }
                if (pipeline == 'searchSuggest') {
                  return [
                    {'title': '倒放的一生', 'badge': '单曲'},
                    {'title': '倒放 - 黄钧泽', 'badge': '专辑'},
                  ];
                }
                return const [];
              },
              onSubmit: submitted.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();

    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.text('七里香'), findsOneWidget);
    expect(find.text('热搜推荐'), findsOneWidget);
    expect(find.text('我不难过'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '倒放');
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pumpAndSettle();

    expect(find.text('单曲'), findsOneWidget);
    expect(find.text('专辑'), findsOneWidget);

    await tester.tap(find.text('单曲'));
    await tester.pumpAndSettle();

    expect(submitted, ['倒放的一生']);
    expect(await DslSearchHistoryStore.load('zhenyin-music'), ['倒放的一生', '七里香']);
  });

  testWidgets('DslModernSearchBox disables global InputDecorationTheme border bleed and supports D-pad popover submit', (tester) async {
    DslSearchHistoryStore.testMemoryStore = {};
    addTearDown(() => DslSearchHistoryStore.testMemoryStore = null);
    await DslSearchHistoryStore.record('toolkit-tmdb-scraper', '九门');
    final submitted = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Colors.red, width: 1.5),
            ),
          ),
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: DslModernSearchBox(
              initialText: '九门',
              placeholder: '输入片名...',
              appId: 'toolkit-tmdb-scraper',
              showHistory: true,
              onSubmit: submitted.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tf = tester.widget<TextField>(find.byType(TextField));
    expect(tf.decoration?.filled, isFalse);
    expect(tf.decoration?.border, InputBorder.none);
    expect(tf.decoration?.enabledBorder, InputBorder.none);
    expect(tf.decoration?.focusedBorder, InputBorder.none);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.text('九门'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(submitted, ['九门']);
  });
}
