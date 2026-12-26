import 'package:deepcloud_mobile/core/toolkits/audio_search_normalizer.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AudioSearchNormalizer 统一拍平异构搜歌字段并推断 sourceTag', () {
    final normalized = AudioSearchNormalizer.normalizeList([
      {'MUSICRID': 'MUSIC_110246', 'song': '葡萄成熟时', 'singer': '陈奕迅', 'picture': 'https://img/1.jpg'},
      {'id': '66285', 'name': '富士山下', 'artist': '陈奕迅'},
      {'id': '', 'title': '缺少ID应被丢弃'},
      {'id': '123', 'title': ''},
    ]);

    expect(normalized.length, 2);
    expect(normalized[0]['id'], '110246');
    expect(normalized[0]['kwRid'], '110246');
    expect(normalized[0]['title'], '葡萄成熟时');
    expect(normalized[0]['artist'], '陈奕迅');
    expect(normalized[0]['sourceTag'], 'kw');
    expect(normalized[0]['cover'], 'https://img/1.jpg');

    expect(normalized[1]['id'], '66285');
    expect(normalized[1]['sourceTag'], 'wy');
    expect(normalized[1]['subtitle'], '陈奕迅');
  });

  test('ToolkitResourceEntry.sharedToPool 默认 false 并支持 JSON 往返', () {
    const def = ToolkitResourceEntry(
      id: 'app_zhenyin-music__kw',
      kind: 'app_contributed_source',
      domain: 'audio',
      originType: UnifiedSourceDomain.originRuleRegistered,
      ownerAppId: 'zhenyin-music',
      title: '酷我搜歌通道',
    );
    expect(def.sharedToPool, isFalse);
    expect(def.toJson().containsKey('sharedToPool'), isFalse);

    final shared = def.copyWith(sharedToPool: true);
    expect(shared.toJson()['sharedToPool'], isTrue);
    final decoded = ToolkitResourceEntry.fromJson(shared.toJson());
    expect(decoded.sharedToPool, isTrue);
  });
}
