import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('影探4K与海阔二级详情页参数继承与透传专项回归 (YT Detail PageParams Feature)', () {
    test('1. HikerActionDispatcher.extractPageParams 正确提取并深度合并 extra、nested pageParams 与 query', () {
      // 场景 1.1：普通 extra
      final item1 = RuleItem(
        title: '庆余年 第二季',
        url: 'hiker://page/detail#noHistory##immersiveTheme#',
        colType: ArticleColType.movie3,
        extra: {'id': '10086', 'tag': 'hot'},
      );
      final params1 = HikerActionDispatcher.extractPageParams(item1, item1.url!);
      expect(params1['id'], equals('10086'));
      expect(params1['tag'], equals('hot'));
      expect(params1['title'], equals('庆余年 第二季'));

      // 场景 1.2：嵌套 params 与 pageParams
      final item2 = RuleItem(
        title: '繁花',
        url: 'hiker://page/detail',
        colType: ArticleColType.movie3,
        extra: {
          'params': {'vod_id': '999', 'director': '王家卫'},
          'pageParams': jsonEncode({'year': '2023'}),
        },
      );
      final params2 = HikerActionDispatcher.extractPageParams(item2, item2.url!);
      expect(params2['vod_id'], equals('999'));
      expect(params2['director'], equals('王家卫'));
      expect(params2['year'], equals('2023'));

      // 场景 1.3：URL Query 参数拥有最高优先级覆盖
      final item3 = RuleItem(
        title: '狂飙',
        url: 'hiker://page/detail?id=88888&source=4k#noLoading#',
        colType: ArticleColType.movie3,
        extra: {'id': '11111'},
      );
      final params3 = HikerActionDispatcher.extractPageParams(item3, item3.url!);
      expect(params3['id'], equals('88888'));
      expect(params3['source'], equals('4k'));
    });

    test(r'2. 沙箱中 MY_PARAMS、getParam 与 $.require 模块能够正确获取电影参数并消除“缺少影片参数”', () async {
      // 构造包含 yt 子模块和 detail 子页面定义的真实海阔规则
      final ytModuleCode = r'''
        var YT = {
          detail: function() {
            var id = '';
            try { if (MY_PARAMS && MY_PARAMS.id) id = String(MY_PARAMS.id); } catch (e) {}
            if (!id) { try { id = String(getParam('id') || ''); } catch (e2) {} }
            if (!id) {
              setResult([{ title: '缺少影片参数', col_type: 'text_center_1', url: 'hiker://empty' }]);
              return;
            }
            // 成功提取到 id，输出详情与选集
            var d = [];
            d.push({
              title: '影片详情 [ID:' + id + ']',
              desc: '评分: 9.8\n导演: 张艺谋',
              col_type: 'movie_1_vertical_pic_blur',
              url: 'hiker://empty'
            });
            d.push({
              title: '第1集',
              col_type: 'text_3',
              url: 'https://test.m3u8#isVideo=true#'
            });
            setResult(d);
          }
        };
        $.exports = YT;
      ''';

      final rule = HikerRule(
        id: 'yt_4k_test',
        title: '影探4K测试',
        url: 'https://mock.yt.com',
        findRule: 'js:[]',
        pages: jsonEncode([
          {
            'name': 'yt',
            'path': 'yt',
            'rule': ytModuleCode,
          },
          {
            'name': '详情',
            'path': 'detail',
            'rule': "js:\$.require('yt').detail()",
          }
        ]),
      );

      final item = RuleItem(
        title: '流浪地球 2',
        url: 'hiker://page/detail#noHistory##immersiveTheme#',
        colType: ArticleColType.movie3,
        extra: {'id': '778899'},
      );

      // 提取聚合参数
      final pageParams = HikerActionDispatcher.extractPageParams(item, item.url!);

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: item.url!,
        page: 1,
        input: item.url!,
        initialPageParams: pageParams,
      );

      // 执行详情页规则
      final subPageInfo = engine.getSubPage('detail');
      final code = subPageInfo?['rule']?.toString() ?? engine.getSubPageRule('detail') ?? '';
      expect(code.isNotEmpty, isTrue);

      final result = await engine.executeCode(code);

      // 严格断言：不再返回“缺少影片参数”，而是正确解析出详情和选集
      expect(result.isNotEmpty, isTrue);
      expect(result.first.title, contains('影片详情 [ID:778899]'));
      expect(result.any((it) => it.title == '缺少影片参数'), isFalse);
      expect(result.any((it) => it.title == '第1集'), isTrue);

      engine.dispose();
    });

    test('3. PageFrame 携带 pageParams，原地刷新后参数持续保持且沙箱取值稳定', () async {
      final rule = HikerRule(
        id: 'test_subpage_refresh',
        title: '测试子页面刷新',
        url: 'hiker://empty',
        findRule: 'js:[]',
      );

      final initialItem = RuleItem(
        title: '三体',
        url: 'hiker://page/detail',
        extra: {'id': 'santi_001'},
      );

      final initialParams = HikerActionDispatcher.extractPageParams(initialItem, initialItem.url!);
      final frame = PageFrame(
        sessionId: 'test_session_1',
        rule: rule,
        entry: 'subpage',
        targetUrl: initialItem.url!,
        pageTitle: initialItem.title,
        subpagePath: 'detail',
        parentItem: initialItem,
        pageParams: initialParams,
      );

      // 模拟栈帧原地拷贝刷新
      final refreshedFrame = frame.copyWith(
        items: [RuleItem(title: '已加载项', url: 'hiker://empty')],
      );
      expect(refreshedFrame.pageParams, isNotNull);
      expect(refreshedFrame.pageParams!['id'], equals('santi_001'));

      // 验证重新初始化沙箱携带该 frame.pageParams 时参数完全保留
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: refreshedFrame.targetUrl,
        page: 1,
        initialPageParams: refreshedFrame.pageParams,
      );

      final testResult = await engine.executeCode('''
        js:
        setResult([{
          title: 'PARAMS_CHECK: ' + getParam('id') + ' / ' + (MY_PARAMS.id || ''),
          url: 'hiker://empty'
        }]);
      ''');

      expect(testResult.isNotEmpty, isTrue);
      expect(testResult.first.title, equals('PARAMS_CHECK: santi_001 / santi_001'));

      engine.dispose();
    });
  });
}
