import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('飞鸟轻音交互协议与详情页流转回归测试', () {
    test('1. input:// 结构化 JSON 交互协议解析与占位符/默认值提取测试', () {
      const rawInputUrl =
          r'input://{"value":"倒放的一生","hint":"输入歌名或歌手","js":"(function(){try{putMyVar(\x27fn_kw\x27, input);}catch(e){try{putVar(\x27fn_kw\x27, input);}catch(e2){}} try{putMyVar(\x27fn_pn\x27,\x271\x27);}catch(e3){}refreshPage();return \x27toast://已搜索 \x27 + input;})()"}';

      final action = HikerActionParser.parseScriptAction(rawInputUrl);
      expect(action, isNotNull);
      expect(action!.marker, equals('input'));
      expect(action.extra?['value'], equals('倒放的一生'));
      expect(action.extra?['hint'], equals('输入歌名或歌手'));
      expect(action.extra?['js'], contains("putMyVar"));

      // 验证 baseUrl 不再携带整段裸露 JSON
      expect(action.baseUrl.startsWith(r'input://{'), isFalse);
      expect(action.baseUrl, equals('input://输入歌名或歌手'));

      // 验证提示提取不以 '{' 开头
      final prompt = HikerActionDispatcher.extractInteractionPrompt(
        action.baseUrl,
        defaultPrompt: '输入关键词',
      );
      expect(prompt.startsWith('{'), isFalse);
      expect(prompt, equals('输入歌名或歌手'));

      // 验证默认输入值提取正确回填
      final defaultValue = HikerActionDispatcher.extractInteractionDefaultValue(
        action.baseUrl,
        extra: action.extra,
      );
      expect(defaultValue, equals('倒放的一生'));
    });

    test('2. 飞鸟轻音歌曲卡片点击调度与二级详情执行验证', () async {
      final rawRuleJson = File('test/fixtures/feiniao_rule.json').readAsStringSync();
      final ruleMap = jsonDecode(rawRuleJson) as Map<String, dynamic>;
      final rule = HikerRule.fromJson(ruleMap);

      final cardItem = RuleItem(
        title: '倒放的一生',
        colType: ArticleColType.movie3,
        url:
            r'#noLoading#@lazyRule=.js:(function (id, nm, ar, pic, al, s5) { var M = $.require("fn"); return $(M.detailUrl(id, nm, ar, pic, al, s5)).rule(function () { $.require("fn").detail(); }); })("354326588", "倒放的一生", "Ella陈嘉桦/吴克群 (七月的星期七)", "https://img4.kuwo.cn/star/albumcover/500/2024/05/29/1897092928.jpg", "倒放的一生", "k歌之王")',
      );

      bool refreshCalled = false;
      bool forwardDetailCalled = false;
      String? capturedTargetUrl;
      String? capturedInlineRule;

      await HikerActionDispatcher.dispatchClick(
        context: _FakeBuildContext(),
        item: cardItem,
        rule: rule,
        onVarChanged: (k, v) {},
        onRefresh: () {
          refreshCalled = true;
        },
        onPlayVideo: (v, t) {},
        onForwardDetail: (it, targetUrl, {inlineRule}) async {
          forwardDetailCalled = true;
          capturedTargetUrl = targetUrl;
          capturedInlineRule = inlineRule;
        },
        currentUrl: 'hiker://empty##1',
      );

      expect(forwardDetailCalled, isTrue);
      expect(refreshCalled, isFalse);
      expect(capturedTargetUrl, contains('id=354326588'));
      expect(capturedInlineRule, contains(r'$.require("fn").detail()'));

      // 验证携带 capturedTargetUrl 和 capturedInlineRule 初始化沙箱并执行二级详情
      final detailEngine = HikerJsEngine(rule: rule);
      await detailEngine.initSandbox(
        currentUrl: capturedTargetUrl!,
        page: 1,
        input: capturedTargetUrl!,
      );

      final cleanCode =
          HikerJsEngine.cleanJsCodePrefix(capturedInlineRule!);
      final detailItems = await detailEngine.executeCode(cleanCode);

      expect(detailItems.isNotEmpty, isTrue);
      final hasQualityOrLyric = detailItems.any((it) =>
          it.title.contains('音质') ||
          it.title.contains('SQ') ||
          it.title.contains('HQ') ||
          it.title.contains('歌词') ||
          it.title.contains('Ella') ||
          it.desc?.contains('歌词') == true);
      expect(hasQualityOrLyric, isTrue);

      detailEngine.dispose();
    });
  });
}

class _FakeBuildContext implements BuildContext {
  @override
  bool get mounted => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
