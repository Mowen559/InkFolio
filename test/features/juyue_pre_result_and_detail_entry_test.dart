import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/action/action_rule_nav_helper.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('聚阅 setPreResult 操作栏留存与源详情进入修复测试', () {
    test('setPreResult 后子源抛错调用 deleteItemByCls 与 setResult 时，完整保留切换操作栏', () async {
      final rule = HikerRule(
        id: 'test_juyue_pre',
        title: '聚阅',
        url: 'hiker://empty',
        findRule: 'js:[]',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      const script = r'''
        js:
        var d = [
          { title: '樱花动漫_zkk78', url: 'hiker://empty', col_type: 'icon_5' },
          { title: '频道', url: 'hiker://empty', col_type: 'icon_5', extra: { id: 'sourcemenu' } },
          { title: '发现', url: 'hiker://empty', col_type: 'icon_5' },
          { title: '收藏', url: 'hiker://empty', col_type: 'icon_5' },
          { title: '管理', url: 'hiker://empty', col_type: 'icon_5' },
          { title: 'Loading', url: 'hiker://empty', col_type: 'pic_1_center', extra: { cls: 'loading_gif' } }
        ];
        setPreResult(d);
        d = [];
        try {
          throw new Error('HTTP timeout');
        } catch (e) {
          d.push({ title: '樱花动漫_zkk78🐭>主页>加载异常', desc: e.message, url: 'hiker://empty', col_type: 'text_center_1' });
        }
        deleteItemByCls('loading_gif');
        setResult(d);
        updateItem('sourcemenu', { title: '历史', url: 'hiker://history?rule=聚阅' });
      ''';

      final items = await engine.executeCode(script);
      expect(items.any((it) => it.title == '樱花动漫_zkk78'), isTrue);
      expect(items.any((it) => it.title == '管理'), isTrue);
      expect(items.any((it) => it.title == '历史'), isTrue);
      expect(items.any((it) => it.extra['cls'] == 'loading_gif'), isFalse);
      expect(items.last.title, '樱花动漫_zkk78🐭>主页>加载异常');

      engine.dispose();
    });

    test('extractHeroBanner 能从聚阅 二级X5样式.html x5_webview_single 卡片提取原生海报横幅', () {
      final frame = PageFrame(
        sessionId: 's1',
        rule: HikerRule(id: 'jy', title: '聚阅', url: 'hiker://empty'),
        entry: 'detail',
        targetUrl: 'hiker://empty?type=影视&page=fypage#autoCache##immersiveTheme#',
        pageTitle: '凡人修仙传',
        items: const [],
      );
      expect(HomeInlinePlayerHost.isImmersiveFrame(frame, canPopStack: true), isTrue);

      final items = [
        RuleItem(
          title: '',
          desc: 'list&&295',
          colType: ArticleColType.x5WebviewSingle,
          url: 'file:///C:/rules/dzHouse/html/二级X5样式.html?url={"片名":"凡人修仙传","图片":"https://img.example/a.jpg","状态":"更新至100集"}',
          extra: const {'id': 'x5新样式'},
        ),
        RuleItem(title: '第01集', url: 'https://cdn.example/1.m3u8', colType: ArticleColType.text4),
      ];

      final extracted = HomeInlinePlayerHost.extractHeroBanner(items);
      expect(extracted.banner, isNotNull);
      expect(extracted.banner!.title, contains('凡人修仙传'));
      expect(extracted.remainingItems.length, 1);
      expect(extracted.remainingItems.first.title, '第01集');
    });

    testWidgets('ActionRuleNavHelper 区分聚阅管理子页(#noRecordHistory#)与源详情页(extra.data)', (tester) async {
      final rule = HikerRule(id: 'jy', title: '聚阅', url: 'hiker://empty');
      bool routedToDetail = false;
      bool routedToSubpage = false;

      await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) {
        return Column(
          children: [
            ElevatedButton(
              onPressed: () async {
                final utilityAction = HikerRuleNavAction(
                  targetUrl: 'hiker://empty#noRecordHistory##noHistory##noRefresh#',
                  inlineRule: 'js:SRCSet();',
                );
                await ActionRuleNavHelper.handleRuleNavAction(
                  context: ctx,
                  action: utilityAction,
                  item: RuleItem(title: '本地接口管理', colType: ArticleColType.text1),
                  rule: rule,
                  onVarChanged: (_, __) {},
                  onRefresh: () {},
                  onPlayVideo: (_, __) {},
                  onForwardSubpage: (_, __, ___, {inlineRule}) async {
                    routedToSubpage = true;
                  },
                  onForwardDetail: (_, __, {inlineRule}) async {
                    routedToDetail = true;
                  },
                );
              },
              child: const Text('utility'),
            ),
            ElevatedButton(
              onPressed: () async {
                final sourceDetailAction = HikerRuleNavAction(
                  targetUrl: 'hiker://empty?type=影视&page=fypage#autoCache##immersiveTheme#',
                  inlineRule: 'js:erji();',
                );
                await ActionRuleNavHelper.handleRuleNavAction(
                  context: ctx,
                  action: sourceDetailAction,
                  item: RuleItem(
                    title: '樱花动漫番剧',
                    colType: ArticleColType.movie3,
                    extra: const {
                      'data': {'id': '123', 'name': '樱花动漫_zkk78'},
                      'url': 'https://www.zkk79.com/voddetail/1.html',
                    },
                  ),
                  rule: rule,
                  onVarChanged: (_, __) {},
                  onRefresh: () {},
                  onPlayVideo: (_, __) {},
                  onForwardSubpage: (_, __, ___, {inlineRule}) async {
                    routedToSubpage = true;
                  },
                  onForwardDetail: (_, __, {inlineRule}) async {
                    routedToDetail = true;
                  },
                );
              },
              child: const Text('detail'),
            ),
          ],
        );
      })));

      await tester.tap(find.text('utility'));
      await tester.pump();
      expect(routedToSubpage, isTrue);
      expect(routedToDetail, isFalse);

      routedToSubpage = false;
      routedToDetail = false;
      await tester.tap(find.text('detail'));
      await tester.pump();
      expect(routedToDetail, isTrue);
      expect(routedToSubpage, isFalse);
    });
  });
}
