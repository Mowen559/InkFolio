import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item_filter.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    try {
      final db = await AppDatabase.instance.database;
      await db.close();
    } catch (_) {}
  });

  group('海阔小程序搜索框过滤规范与 findItem 空指针安全防御测试', () {
    test('1. RuleItemFilter 能够全面识别并覆盖小程序搜索输入框，并在 sou/search 语境下隐藏', () {
      final ypjSearchInput = RuleItem(
        title: '搜索',
        desc: '请输入关键词/链接',
        colType: ArticleColType.input,
        extra: {'id': '12345ss', 'defaultValue': ''},
        url: r"js:putMyVar('s', input);refreshPage();",
      );

      final iconSearchInput = RuleItem(
        title: '🔍',
        desc: '搜你想搜的...',
        colType: ArticleColType.input,
        url: 'hiker://search?s=',
      );

      final normalCard = RuleItem(
        title: '阿里网盘资源列表',
        colType: ArticleColType.text1,
        url: 'hiker://page/aliyun',
      );

      final captchaInput = RuleItem(
        title: '输入验证码',
        desc: '请输入图片验证码过盾',
        colType: ArticleColType.input,
      );

      final tokenInput = RuleItem(
        title: 'Token配置',
        desc: '请输入阿里云盘RefreshToken',
        colType: ArticleColType.input,
      );

      // 断言搜索特征判定
      expect(RuleItemFilter.isExplicitSearchInput(ypjSearchInput), isTrue);
      expect(RuleItemFilter.isExplicitSearchInput(iconSearchInput), isTrue);
      expect(RuleItemFilter.isExplicitSearchInput(captchaInput), isFalse);
      expect(RuleItemFilter.isExplicitSearchInput(tokenInput), isFalse);

      final allItems = [
        ypjSearchInput,
        iconSearchInput,
        normalCard,
        captchaInput,
        tokenInput,
      ];

      // 测试场景 A: 在二级搜索页面 (entry == 'subpage', path == 'sou') 开启 hideRuleSearch
      final filteredSou = RuleItemFilter.filterDisplayItems(
        items: allItems,
        isRootHome: false,
        hideRuleSearch: true,
        entry: 'subpage',
        path: 'sou',
      );

      expect(filteredSou.contains(ypjSearchInput), isFalse, reason: '云盘君搜索输入框在 sou 页面必须被过滤');
      expect(filteredSou.contains(iconSearchInput), isFalse, reason: '常规搜索输入框在 sou 页面必须被过滤');
      expect(filteredSou.contains(normalCard), isTrue, reason: '普通资源卡片必须保留');
      expect(filteredSou.contains(captchaInput), isTrue, reason: '验证码输入框严禁被误杀');
      expect(filteredSou.contains(tokenInput), isTrue, reason: 'Token配置输入框严禁被误杀');

      // 测试场景 B: 未开启 hideRuleSearch 时，自带搜索输入框完整保留
      final unfiltered = RuleItemFilter.filterDisplayItems(
        items: allItems,
        isRootHome: true,
        hideRuleSearch: false,
      );
      expect(unfiltered.contains(ypjSearchInput), isTrue);
    });

    test('2. findItem 在条目不存在时具备安全空对象兜底，绝对不抛 cannot read property extra of null', () async {
      final dummyRule = HikerRule(
        id: '1',
        title: '云盘君.简',
        author: 'test',
        version: '1',
        url: 'hiker://empty',
      );

      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      // 模拟《云盘君.简》的关键词点击回填代码：let extra = findItem(id + "ss").extra;
      final evalRet = engine.jsRuntime.evaluate(r"""
        (function() {
          var id = 'test_999';
          var extra = findItem(id + 'ss').extra;
          extra.defaultValue = '阿凡达';
          updateItem({ extra: extra });
          return extra.defaultValue;
        })()
      """);

      expect(evalRet.isError, isFalse, reason: 'findItem 绝不能抛出 cannot read property extra of null');
      expect(evalRet.stringResult, equals('阿凡达'));
      engine.dispose();
    });

    test('3. initSandbox 注入 initialItems 时，findItem 能够精准定位页面条目并保留原始 extra', () async {
      final dummyRule = HikerRule(
        id: '1',
        title: '云盘君.简',
        author: 'test',
        version: '1',
        url: 'hiker://empty',
      );

      final initialItems = [
        RuleItem(
          title: '搜索',
          desc: '请输入关键词/链接',
          colType: ArticleColType.input,
          extra: {
            'id': 'main_ss',
            'defaultValue': '流浪地球',
            'customTag': 'hiker_cloud',
          },
        ),
      ];

      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(
        currentUrl: 'hiker://empty',
        initialItems: initialItems,
      );

      final evalRet = engine.jsRuntime.evaluate(r"""
        (function() {
          var item = findItem('main_ss');
          var tag = item.extra.customTag;
          var oldVal = item.extra.defaultValue;
          item.extra.defaultValue = '星际穿越';
          return tag + '::' + oldVal + '->' + item.extra.defaultValue;
        })()
      """);

      expect(evalRet.isError, isFalse);
      expect(evalRet.stringResult, equals('hiker_cloud::流浪地球->星际穿越'));
      engine.dispose();
    });
  });
}
