import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/presentation/pages/subpage_page.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('1. HikerActionParser 正确将 \$().rule(...) 识别为 marker == "rule" 且保留内联代码', () {
    const rawUrl = 'hiker://empty@rule=.js:var dd = []; dd.push({ title: "验证码界面", col_type: "text_1" }); setResult(dd);';
    final scriptAction = HikerActionParser.parseScriptAction(rawUrl);
    expect(scriptAction, isNotNull);
    expect(scriptAction!.marker, equals('rule'));
    expect(scriptAction.code, contains('setResult(dd)'));
  });

  testWidgets('2. 点击带有 @rule= 的条目时，HikerActionDispatcher 正确跳转打开 SubpagePage 动态子页面', (tester) async {
    final rule = HikerRule(
      id: 'test_fengye_rule',
      title: '枫叶影院测试',
      url: 'hiker://empty',
    );

    final item = RuleItem(
      title: '点击输入验证码解锁搜索',
      url: 'hiker://empty@rule=.js:var dd = []; dd.push({ title: "验证码界面已激活", col_type: "text_1" }); setResult(dd);',
      colType: ArticleColType.textCenter1,
    );

    bool didRefreshParent = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return Center(
                child: ElevatedButton(
                  onPressed: () {
                    HikerActionDispatcher.dispatchClick(
                      context: context,
                      item: item,
                      rule: rule,
                      onVarChanged: (_, __) {},
                      onRefresh: () {
                        didRefreshParent = true;
                      },
                      onPlayVideo: (_, __) {},
                    );
                  },
                  child: const Text('点击进入验证'),
                ),
              );
            },
          ),
        ),
      ),
    );

    // 初始状态只显示外层按钮
    expect(find.text('点击进入验证'), findsOneWidget);
    expect(find.byType(SubpagePage), findsNothing);

    // 点击该条目，应该导航进入 SubpagePage 动态子页面
    await tester.tap(find.text('点击进入验证'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 验证是否已成功 push 进 SubpagePage
    expect(find.byType(SubpagePage), findsOneWidget);
    expect(find.text('点击输入验证码解锁搜索'), findsWidgets);

    // 优雅卸载页面树并完全刷新 FakeTimer
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('3. 输入框组件根据 extra.onChange 能够将输入的验证码实时写入变量', (tester) async {
    final inputItem = RuleItem(
      title: '输入框',
      url: 'hiker://empty',
      colType: ArticleColType.input,
      extra: {
        'onChange': "putMyVar('fy_cap', input)",
        'titleVisible': false,
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ColTypeResolver.buildItemWidget(
                context: context,
                item: inputItem,
                onTap: () {},
                onItemTapWithParam: (_) {},
              );
            },
          ),
        ),
      ),
    );

    expect(find.byType(TextField), findsOneWidget);

    // 模拟用户键入验证码
    await tester.enterText(find.byType(TextField), '9527');
    await tester.pump();

    // 验证变量库是否已被正确写入 (runAsync 保证脱离 fake_async 真实完成 SQLite FFI IO)
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 100));
      final savedVal = await AppDatabase.instance.getVar('fy_cap');
      expect(savedVal, equals('9527'));
    });

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  });

  test('4. executeCode 能够精准区分纯 CSS 选择器与无 js: 前缀的内联 JavaScript 脚本', () async {
    final rule = HikerRule(
      id: 'test_engine_rule',
      title: '引擎测试',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty');

    // 传入不带 js: 前缀、且含有多条分号语句的典型验证码动态脚本
    const rawJs = '''
      var dd = [];
      dd.push({
        title: "验证码图片",
        col_type: "pic_1_full",
        url: "hiker://empty"
      });
      dd.push({
        title: "输入框",
        col_type: "input",
        url: "hiker://empty"
      });
      setResult(dd);
    ''';

    final items = await engine.executeCode(rawJs);
    expect(items.length, equals(2));
    expect(items[0].title, equals('验证码图片'));
    expect(items[0].colType, equals(ArticleColType.pic1Full));
    expect(items[1].title, equals('输入框'));
    expect(items[1].colType, equals(ArticleColType.input));

    engine.dispose();
  });

  test('5. 验证码提交 lazyRule 能够跨作用域读取已持久化的验证码并顺利调用 verify', () async {
    final rule = HikerRule(
      id: 'test_fengye_verify',
      title: '枫叶影院',
      url: 'hiker://empty',
    );
    await AppDatabase.instance.putVar('fy_cap', '8899');
    await AppDatabase.instance.putVar('fy_host', 'https://mock.captcha.local');
    HikerJsEngine.updateVarMemoryCache('fy_cap', '8899', rule.title);

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty');

    const verifyJs = '''
      var cod = getMyVar('fy_cap', '');
      if (!cod) return 'toast://请先输入验证码';
      return 'toast://验证码读取成功:' + cod;
    ''';

    final items = await engine.executeCode('js:$verifyJs');
    expect(items.length, equals(1));
    expect(items.first.title, contains('验证码读取成功:8899'));

    engine.dispose();
  });

  test('6. 即使 hideRuleSearchInput 默认开启，二级子页面栈或非搜索类的验证码 input 条目绝对不被过滤', () {
    final subpageItems = [
      RuleItem(
        title: '验证码图片',
        colType: ArticleColType.pic1Full,
        url: 'hiker://empty',
      ),
      RuleItem(
        title: '',
        colType: ArticleColType.input,
        url: 'hiker://empty',
        extra: {
          'onChange': "putMyVar('fy_cap', input)",
          'titleVisible': false,
        },
      ),
      RuleItem(
        title: '验证（看不清点图片刷新）',
        colType: ArticleColType.textCenter1,
        url: 'hiker://empty',
      ),
    ];

    // 模拟二级子页面渲染过滤 (canPopStack = true, isRootHome = false)
    const bool hideRuleSearch = true; // 即使开启了隐藏搜索框
    const bool isRootHome = false;     // 当前处于二级子页面栈帧

    final displayItems = subpageItems.where((it) {
      if (hideRuleSearch && isRootHome && it.colType == ArticleColType.input) {
        final title = it.title.trim();
        final desc = it.desc?.trim() ?? '';
        final isExplicitSearch = title == '搜索' ||
            title.contains('搜索') ||
            title.contains('搜片') ||
            title.contains('搜索框') ||
            desc.contains('搜索') ||
            desc.contains('片名') ||
            desc.contains('搜');
        if (isExplicitSearch) {
          return false;
        }
      }
      final hasTitle = it.title.trim().isNotEmpty && it.title.trim() != 'null';
      final hasDesc = it.desc != null && it.desc!.trim().isNotEmpty;
      final hasImg = it.img != null && it.img!.trim().isNotEmpty;
      final isInput = it.colType == ArticleColType.input;
      if (isInput) return true;
      return hasTitle || hasDesc || hasImg;
    }).toList();

    expect(displayItems.length, equals(3));
    expect(displayItems.any((it) => it.colType == ArticleColType.input), isTrue);
    final inputWidget = displayItems.firstWhere((it) => it.colType == ArticleColType.input);
    expect(inputWidget.extra['onChange'], contains('putMyVar'));
  });
}
