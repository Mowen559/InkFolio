import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/shims/gm_userscript_shim.dart';
import 'package:deepcloud_mobile/core/market/hiker_adblock_token_parser.dart';

void main() {
  group('P2 GM Shim & Adblock Token Parser', () {
    test('GmUserscriptShim script contains GM_* and applyPlayRule definitions', () {
      final script = GmUserscriptShim.build();
      expect(script.contains('global.GM_xmlhttpRequest'), isTrue);
      expect(script.contains('global.GM_getValue'), isTrue);
      expect(script.contains('global.GM_setValue'), isTrue);
      expect(script.contains('global.applyPlayRule'), isTrue);
    });

    test('HikerAdblockTokenParser distinguishes ad_block and ad_url tokens', () {
      final adBlock = HikerAdblockTokenParser.parse('海阔视界￥ad_block￥example.org##.ad-box');
      expect(adBlock, isNotNull);
      expect(adBlock!.kind, HikerAdblockKind.adBlock);
      expect(adBlock.rules, ['example.org##.ad-box']);

      final adUrl = HikerAdblockTokenParser.parse('||ads.example.org^\n||pop.example.org^');
      expect(adUrl, isNotNull);
      expect(adUrl!.kind, HikerAdblockKind.adUrl);
      expect(adUrl.rules.length, 2);

      // 回归保护：单行小程序 JSON 或口令中即使包含 ## 分隔符，绝不能误判为广告拦截规则
      expect(
        HikerAdblockTokenParser.parse('{"title":"测试","url":"https://example.invalid/##tag","find_rule":"js:setResult([]);"}'),
        isNull,
      );
      expect(
        HikerAdblockTokenParser.parse('海阔视界￥home_rule_url￥https://example.invalid/a##b'),
        isNull,
      );
      expect(
        HikerAdblockTokenParser.parse('base64://eyJ0aXRsZSI6InRlc3QifQ==##suffix'),
        isNull,
      );
    });
  });
}
