import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';
import 'package:deepcloud_mobile/core/toolkits/hls_ad_rule_source_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';

void main() {
  tearDown(() => M3u8CleanerService.instance.setUserAdRules(const []));

  test('UnifiedSourceDomain 为 ad-filter 与 hls_ad_rule 暴露中文短徽标「去广」', () {
    expect(UnifiedSourceDomain.shortLabelForRole('ad-filter'), '去广');
    expect(UnifiedSourceDomain.shortLabelForKind('hls_ad_rule'), '去广');
  });

  test('parseRulesJson 支持单对象 / 数组 / {rules:[...]} 并过滤无 regex 项', () {
    final single = HlsAdRuleSourceBridge.parseRulesJson(
      '{"name":"测试规则","hosts":["example.com"],"regex":["15.5","promo_.*\\\\.ts"]}',
    );
    expect(single.length, 1);
    expect(single.first.name, '测试规则');
    expect(single.first.hosts, ['example.com']);
    expect(single.first.regex.length, 2);

    final arr = HlsAdRuleSourceBridge.parseRulesJson(
      '[{"name":"A","regex":["12"]},{"name":"无效空规则","regex":[]}]',
    );
    expect(arr.length, 1);
    expect(arr.first.name, 'A');

    final wrapped = HlsAdRuleSourceBridge.parseRulesJson(
      '{"rules":[{"hosts":"a.example,b.example","regex":"sample_ad"}]}',
    );
    expect(wrapped.length, 1);
    expect(wrapped.first.hosts, ['a.example', 'b.example']);
    expect(wrapped.first.regex, ['sample_ad']);

    expect(() => HlsAdRuleSourceBridge.parseRulesJson('"invalid"'), throwsFormatException);
  });

  test('toResourceEntry 与 extractRule 往返一致，且 applyEntries 实时联动 M3u8CleanerService', () {
    final rule = HlsAdRuleSourceBridge.parseRulesJson(
      '{"name":"示例去广","hosts":["cdn.example.com"],"regex":["15"]}',
    ).first;
    final entry = HlsAdRuleSourceBridge.toResourceEntry(rule, group: '自定义去广包');
    expect(entry.kind, 'hls_ad_rule');
    expect(entry.effectiveDomain, UnifiedSourceDomain.video);
    expect(entry.roles, ['ad-filter']);
    expect(entry.originType, UnifiedSourceDomain.originUserImported);
    expect(entry.group, '自定义去广包');

    final parsedBack = HlsAdRuleSourceBridge.extractRule(entry);
    expect(parsedBack?.hosts, ['cdn.example.com']);
    expect(parsedBack?.regex, ['15']);

    const playlist = '''#EXTM3U
#EXT-X-TARGETDURATION:10
#EXTINF:5.0,
https://cdn.example.com/v/seg_1.ts
#EXTINF:5.0,
https://cdn.example.com/v/seg_2.ts
#EXT-X-DISCONTINUITY
#EXTINF:5.0,
https://cdn.example.com/v/seg_ad1.ts
#EXTINF:5.0,
https://cdn.example.com/v/seg_ad2.ts
#EXTINF:5.0,
https://cdn.example.com/v/seg_ad3.ts
#EXT-X-DISCONTINUITY
#EXTINF:5.0,
https://cdn.example.com/v/seg_3.ts
#EXTINF:5.0,
https://cdn.example.com/v/seg_4.ts
#EXT-X-ENDLIST''';

    // 启用规则 -> 15s 块被剔除
    expect(HlsAdRuleSourceBridge.applyEntries([entry]), 1);
    final cleanedOn = M3u8CleanerService.instance.fixM3u8('https://cdn.example.com/v/index.m3u8', playlist);
    expect(cleanedOn.contains('seg_ad1.ts'), isFalse);

    // 停用规则 -> 立即生效，规则集清空
    expect(HlsAdRuleSourceBridge.applyEntries([entry.copyWith(enabled: false)]), 0);
    expect(M3u8CleanerService.instance.userAdRules, isEmpty);
  });
}
