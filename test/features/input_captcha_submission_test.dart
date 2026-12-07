import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('1. HikerActionParser 正确识别 input 裸 JS 表达式且保护多语句脚本不被 splitActionPipeline 误切', () {
    expect(
      HikerActionParser.isDirectInputJsUrl("'toast://你输入的是' + input"),
      isTrue,
    );
    expect(
      HikerActionParser.isDirectInputJsUrl("input ? 'hiker://page/s?k=' + input : 'toast://空'"),
      isTrue,
    );
    expect(HikerActionParser.isDirectInputJsUrl('hiker://empty'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('toast://hello'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('https://example.com/?q=**'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('magnet:?xt=urn:btih:abc&dn=input_track'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('video://cdn.example.com/input.mp4'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('fileSelect://picker'), isFalse);
    expect(HikerActionParser.isDirectInputJsUrl('my_input_value'), isFalse);
    expect(HikerActionParser.parseScriptAction('magnet:?xt=urn:btih:abc&dn=input_track'), isNull);

    final multiStmt = HikerActionParser.splitActionPipeline(
      "putMyVar('cap', input); refreshPage();",
    );
    expect(multiStmt, equals(["putMyVar('cap', input); refreshPage();"]));

    final quotedExpr = HikerActionParser.splitActionPipeline(
      "'toast://A;' + input",
    );
    expect(quotedExpr, equals(["'toast://A;' + input"]));

    final stdPipeline = HikerActionParser.splitActionPipeline(
      "toast://加载中;@lazyRule=.js:var a = 1; return 'toast://完成';",
    );
    expect(stdPipeline.length, equals(2));
  });

  testWidgets('2. col_type == input 使用裸 JS 表达式 url 提交时正确求值并弹出 Toast', (tester) async {
    final rule = HikerRule(
      id: 'test_input_bare_js',
      title: '裸表达式测试规则',
      url: 'hiker://empty',
    );
    final item = RuleItem(
      title: '确认',
      desc: '请输入验证码',
      url: "'toast://你输入的是' + input",
      colType: ArticleColType.input,
    );

    Future<void>? dispatchFuture;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ColTypeResolver.buildItemWidget(
              context: context,
              item: item,
              onTap: () {},
              onItemTapWithParam: (submitted) {
                dispatchFuture = HikerActionDispatcher.dispatchClick(
                  context: context,
                  item: submitted,
                  rule: rule,
                  onVarChanged: (k, v) =>
                      HikerIsolateRunner.enqueueVarWrite(k, v, rule.title),
                  onRefresh: () {},
                  onPlayVideo: (_, __) {},
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '8866');
    await tester.pump();

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TvFocusable, '确认'));
      await dispatchFuture;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('你输入的是8866'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('3. extra.onChange 同步双写规则命名空间键，彻底覆写历史旧验证码且被独立提交按钮准确读出', (tester) async {
    final rule = HikerRule(
      id: 'test_scoped_captcha_rule',
      title: '测试验证码规则',
      url: 'hiker://empty',
    );

    // 预埋一条已存在的旧命名空间变量（模拟此前提交过错误验证码或规则初始化置空）
    await tester.runAsync(() async {
      await AppDatabase.instance.putVar('测试验证码规则@verify_code', 'OLD_STALE');
    });

    final inputItem = RuleItem(
      title: '确认',
      desc: '请输入图形验证码',
      url: "'toast://你输入的是' + input",
      colType: ArticleColType.input,
      extra: {
        'onChange': "storage0.putMyVar('verify_code', input.trim())",
        'titleVisible': false,
      },
    );

    final submitBtn = RuleItem(
      title: '提交验证',
      colType: ArticleColType.textCenter1,
      url: "hiker://empty@lazyRule=.js:var c = getMyVar('verify_code', ''); return 'toast://已读到验证码:' + c;",
    );

    Future<void>? dispatchFuture;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                ColTypeResolver.buildItemWidget(
                  context: context,
                  item: inputItem,
                  onTap: () {},
                  onItemTapWithParam: (_) {},
                ),
                ElevatedButton(
                  onPressed: () {
                    dispatchFuture = HikerActionDispatcher.dispatchClick(
                      context: context,
                      item: submitBtn,
                      rule: rule,
                      onVarChanged: (k, v) =>
                          HikerIsolateRunner.enqueueVarWrite(k, v, rule.title),
                      onRefresh: () {},
                      onPlayVideo: (_, __) {},
                    );
                  },
                  child: const Text('提交验证'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // titleVisible == false 时应遵循海阔原生规范隐藏输入框内嵌按钮，避免误导用户点击占位按钮
    expect(find.byType(FilledButton), findsNothing);

    await tester.enterText(find.byType(TextField), '  7391  ');
    await tester.pump();
    // 冲刷两笔顺序 SQLite 写入回调，确保 _pendingStorageWrite 在 fakeAsync 中完整闭环
    for (int i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }

    await tester.runAsync(() async {
      await tester.tap(find.text('提交验证'));
      await dispatchFuture;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('已读到验证码:7391'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('4. 点击清空按钮仅清空输入并同步空值，不会误触发提交动作', (tester) async {
    int submitCount = 0;
    final inputItem = RuleItem(
      title: '提交',
      url: "putMyVar('k', input)",
      colType: ArticleColType.input,
      extra: {'onChange': "putMyVar('clear_test_key', input)"},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ColTypeResolver.buildItemWidget(
              context: context,
              item: inputItem,
              onTap: () => submitCount++,
              onItemTapWithParam: (_) => submitCount++,
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'abcd');
    await tester.pump();
    expect(find.byIcon(Icons.clear_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.clear_rounded));
    await tester.pump();
    for (int i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));

    expect(submitCount, equals(0));
    expect(find.text('abcd'), findsNothing);
  });

  testWidgets('5. 具备 detail_find_rule 的规则点击 hiker://empty##fypage 正确流转至详情回调', (tester) async {
    String? forwardedUrl;
    final rule = HikerRule(
      id: 'test_hiker_detail_param',
      title: '参数二级规则',
      url: 'hiker://empty',
      detailFindRule: 'js:setResult([]);',
    );
    final card = RuleItem(
      title: '测试条目',
      url: 'hiker://empty##fypage',
      colType: ArticleColType.text1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                HikerActionDispatcher.dispatchClick(
                  context: context,
                  item: card,
                  rule: rule,
                  onVarChanged: (_, __) {},
                  onRefresh: () {},
                  onPlayVideo: (_, __) {},
                  onForwardDetail: (_, targetUrl, {inlineRule}) async {
                    forwardedUrl = targetUrl;
                  },
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();

    expect(forwardedUrl, equals('hiker://empty##fypage'));
  });
}
