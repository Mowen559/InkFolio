import 'package:deepcloud_mobile/core/market/rule_share_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RuleShareService Short Command & Random Cloud5/Cloud6', () {
    final sampleRule = HikerRule(
      id: '1001',
      title: 'T9影院',
      author: 'WorkBuddy',
      version: '202611121',
      url: 'hiker://empty##fypage',
      colType: 'movie_3',
      type: 'video',
      findRule: 'js: setResult([]);',
    );

    test('buildStandardRuleCommand generates HikerView ￥home_rule_v2￥ command with official prefix and sanitized fields', () {
      final cmd = RuleShareService.instance.buildStandardRuleCommand(sampleRule);
      expect(cmd, startsWith('海阔视界规则分享，当前分享的是：小程序【T9影院】￥home_rule_v2￥base64://@T9影院@'));
      expect(cmd.trimLeft().startsWith('{'), isFalse);

      final cleanMap = RuleShareService.instance.sanitizeRuleForExport(sampleRule);
      expect(cleanMap.containsKey('id'), isFalse, reason: '必须剔除本地 id 避免主键冲突');
      expect(cleanMap.containsKey('source_json'), isFalse, reason: '必须剔除内部 source_json');
      expect(cleanMap['version'], isA<int>());
      expect(cleanMap['version'], 202611121);
    });

    test('pickCloudPasteProviders prioritizes PasteMe (云6oooole) for universal official compatibility', () {
      final service = RuleShareService.instance;
      final pair = service.pickCloudPasteProviders();
      expect(pair.length, 2);
      expect(pair[0], equals(CloudPasteProvider.pasteMe), reason: '首选必须为 PasteMe，确保官方海阔视界与全端 100% 识别');
      expect(pair[1], equals(CloudPasteProvider.cmdIm), reason: 'cmd.im 仅作为网络异常时的静默备选');
    });

    test('parseCmdImLocation and parsePasteMeResponse produce 云5oooole / 云6oooole short commands', () {
      final service = RuleShareService.instance;

      expect(service.parseCmdImLocation('/aBc123'), '云5oooole/xxxxxx/aBc123');
      expect(service.parseCmdImLocation(''), isNull);

      expect(
        service.parsePasteMeResponse({
          'result_code': 'SUCCESS',
          'data': {'path': '9zXyW', 'password': ''},
        }),
        '云6oooole/xxxxxx/9zXyW',
      );
      expect(
        service.parsePasteMeResponse({
          'result_code': 'SUCCESS',
          'data': {'path': '9zXyW', 'password': 'pwd99'},
        }),
        '云6oooole/xxxxxx/9zXyW@pwd99',
      );
    });
  });
}
