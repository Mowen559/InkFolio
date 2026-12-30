import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('RuleItem url Map 归一化', () {
    test('url: {urls: [...]} 生成融合播放载荷并写回 __fusedUrl', () {
      final item = RuleItem.fromJson({
        'title': '玉兔测试影片',
        'desc': '大陆 动作',
        'img': 'https://example.invalid/cover.jpg',
        'col_type': 'movie_2',
        'url': {
          'urls': [
            'https://example.invalid/a/index.m3u8',
            'https://example.invalid/b/index.m3u8',
          ],
        },
      });
      expect(item.url, isNotNull);
      expect(item.url, contains('"urls"'));
      expect(item.extra['__fusedUrl'], item.url);
      final entries = HikerActionParser.parsePlaybackPayload(item.url!);
      expect(entries.length, 2);
      expect(entries.first.url, 'https://example.invalid/a/index.m3u8');
    });

    test('url Map 无 urls 时仍兼容原有 url/shape', () {
      final item = RuleItem.fromJson({
        'title': '普通条目',
        'url': {'url': 'hiker://page/detail', 'actions': []},
      });
      expect(item.url, 'hiker://page/detail');
      expect(item.extra['__fusedUrl'], isNull);
    });
  });
}
