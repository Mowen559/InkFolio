import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('全看网二级详情页面路由与内联规则实测闭环 (契约 #433)', () {
    const rawCardUrl =
        r'https://www.qkw1.com/qkwtv/568269.html#immersiveTheme##autoCache#@rule=js:$.require("erji")';

    test('1. HikerActionParser 正确解构 @rule= 导航动作，并杜绝误判为就地执行脚本', () {
      final scriptAction = HikerActionParser.parseScriptAction(rawCardUrl);
      expect(
        scriptAction,
        isNull,
        reason: '@rule= 必须剥离出就地执行脚本解析器，防止在首页沙箱以错误 URL 就地求值',
      );

      final ruleNav = HikerActionParser.parseRuleAction(rawCardUrl);
      expect(ruleNav, isNotNull);
      expect(
        ruleNav!.targetUrl,
        equals('https://www.qkw1.com/qkwtv/568269.html#immersiveTheme##autoCache#'),
      );
      expect(
        ruleNav.inlineRule,
        equals(r'js:$.require("erji")'),
      );
    });

    testWidgets('2. HikerActionDispatcher 正确将影视卡片派发至 onForwardDetail 并透传 inlineRule', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Container(),
          ),
        ),
      );

      final context = tester.element(find.byType(Container));
      final movieItem = RuleItem(
        title: '兰香如故',
        url: rawCardUrl,
        colType: ArticleColType.movie1,
        img: 'https://pic.qkw1.com/upload/vod/20241024-1/f4773822ff6732cfd1e39a5c8e0344d2.jpg',
      );

      final mockRule = HikerRule(
        id: 'quankan_test',
        title: '全看网',
        url: 'https://www.qkw1.com',
        version: '1',
      );

      String? forwardedTargetUrl;
      String? forwardedInlineRule;
      RuleItem? forwardedItem;

      await HikerActionDispatcher.dispatchClick(
        context: context,
        item: movieItem,
        rule: mockRule,
        onVarChanged: (k, v) {},
        onRefresh: () {},
        onPlayVideo: (url, title) {},
        onForwardDetail: (it, targetUrl, {inlineRule}) async {
          forwardedItem = it;
          forwardedTargetUrl = targetUrl;
          forwardedInlineRule = inlineRule;
        },
      );

      expect(forwardedItem, isNotNull);
      expect(forwardedItem!.title, equals('兰香如故'));
      expect(
        forwardedTargetUrl,
        equals('https://www.qkw1.com/qkwtv/568269.html#immersiveTheme##autoCache#'),
      );
      expect(
        forwardedInlineRule,
        equals(r'js:$.require("erji")'),
      );
    });

    test(r'3. 全看网规则沙箱以真实详情 URL 执行 inlineRule ($.require("erji")) 成功获取完整选集', () async {
      final file = File('test/quankan_rule.json');
      HikerRule rule;
      if (await file.exists()) {
        final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        rule = HikerRule.fromJson(rawJson);
      } else {
        rule = HikerRule(
          id: 'quankan_ai',
          title: '全看网',
          author: '0°CAI',
          version: '1',
          url: 'hiker://empty##fypage',
          findRule: 'js:[]',
        );
      }

      final engine = HikerJsEngine(rule: rule);
      const detailUrl = 'https://www.qkw1.com/qkwtv/568269.html#immersiveTheme##autoCache#';

      await engine.initSandbox(
        currentUrl: detailUrl,
        page: 1,
        input: detailUrl,
      );

      // 提取 inlineRule 并剥离 js:
      var code = r'js:$.require("erji")';
      if (code.startsWith('js:')) {
        code = code.substring(3).trim();
      }

      final items = await engine.executeCode(code);
      engine.dispose();

      expect(items, isNotEmpty, reason: '二级详情沙箱求值必须返回有效内容');
      final hasFailToast = items.any((it) => it.title.contains('详情加载失败'));
      expect(hasFailToast, isFalse, reason: '传入真实详情 URL 后绝不应再出现详情加载失败');

      final episodes = items.where((it) => it.colType == ArticleColType.text2 || it.colType == ArticleColType.flexButton || it.colType == ArticleColType.scrollButton).toList();
      expect(episodes.length, greaterThan(10), reason: '全看网《兰香如故》应成功解析出多集选集');
    }, timeout: const Timeout(Duration(seconds: 45)));
  });
}
