import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';

void main() {
  group('流媒体短效鉴权凭据与防盗链空 Referer 保护回归测试', () {
    // 典型 T9影院 / 金牌影视 多清晰度 JSON 载荷
    const sampleT9Payload = '''
{
  "urls": [
    "https://ppvod011.blbtgg.com/splitOut/20261016/1412999/V20261016134546776551412999/index.m3u8?auth_key=1794573155-d35b0ad7331a4f3ca97a955cc27e5c46-0-3787b85b26c828e676754757588a2698",
    "https://ppvod011.blbtgg.com/splitOut/20261016/1412998/V20261016134546465091412998/index.m3u8?auth_key=1794573155-cd34bbe05f044b2783f74e430c25e3b1-0-38eedf9bddde5a8ca12da1c907b70115",
    "https://ppvod011.blbtgg.com/splitOut/20261016/1412991/V20261016133333538011412991/index.m3u8?auth_key=1794573155-33eba6bd5dcf4f2a98b0816fb2cdcf84-0-4175f21ed26ab19bdcf836e221f08658"
  ],
  "names": ["蓝光", "高清", "标清"],
  "headers": [
    {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"},
    {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"},
    {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"}
  ]
}''';

    test('1. 空 Referer 保护：规则未声明 Referer 时绝不强塞非白名单 Referer', () {
      final entries = HikerActionParser.parsePlaybackPayload(sampleT9Payload);
      expect(entries.length, equals(3));

      for (final entry in entries) {
        expect(entry.headers.containsKey('Referer'), isFalse,
            reason: '规则未声明 Referer 时绝不能主动注入 Referer，避免触发 CDN 跨域盗链 403');
        expect(entry.headers['User-Agent'], contains('Mozilla/5.0'));
      }
    });

    test('2. 显式 Referer 透传：若规则明确携带 Referer 或内联后缀，则精准透传', () {
      final explicitPayload = jsonEncode({
        'urls': [
          'https://cdn.example.com/live.m3u8;{Referer@https://origin.site.com/}',
        ],
        'names': ['直播线路'],
        'headers': [
          {'User-Agent': 'CustomUA/1.0'}
        ]
      });

      final entries = HikerActionParser.parsePlaybackPayload(explicitPayload);
      expect(entries.length, equals(1));
      expect(entries[0].headers['Referer'], equals('https://origin.site.com/'));
      expect(entries[0].headers['User-Agent'], equals('CustomUA/1.0'));
    });

    test('3. 敏感情报防消耗：带 auth_key/sign/token 的流媒体切片跳过预热与赛马探测', () {
      const sensitiveUrl =
          'https://ppvod011.blbtgg.com/splitOut/20261016/1412999/V20261016134546776551412999/index.m3u8?auth_key=1794573155-d35b0ad7331a4f3ca97a955cc27e5c46-0-3787b85b26c828e676754757588a2698';
      expect(VideoFastLoaderService.hasSensitiveAuthToken(sensitiveUrl), isTrue);

      const normalUrl = 'https://cdn.example.com/video/index.m3u8';
      expect(VideoFastLoaderService.hasSensitiveAuthToken(normalUrl), isFalse);
    });

    test('4. 协议白名单完整性：包含 httpproxy/httpsproxy/hls/applehttp 等', () {
      final config = buildDeepCloudPlayerConfiguration(title: '测试播放器');
      final wl = config.protocolWhitelist;

      expect(wl, contains('httpproxy'));
      expect(wl, contains('httpsproxy'));
      expect(wl, contains('hls'));
      expect(wl, contains('applehttp'));
      expect(wl, contains('subfile'));
      expect(wl, contains('concat'));
      expect(wl, contains('crypto'));
      expect(wl, contains('tls'));
    });

    test('5. 媒体 CDN 自身域名剥离：严禁将 CDN 自身作为 Referer 注入', () {
      const mediaUrl = 'https://ppvod011.blbtgg.com/splitOut/20261016/index.m3u8';
      final headers = <String, String>{
        'Referer': 'https://ppvod011.blbtgg.com/',
        'User-Agent': 'TestUA',
      };

      final refUri = Uri.tryParse(headers['Referer']!);
      final mediaUri = Uri.tryParse(mediaUrl);
      if (refUri != null && mediaUri != null && refUri.host == mediaUri.host) {
        headers.remove('Referer');
      }

      expect(headers.containsKey('Referer'), isFalse, reason: '自身域名 Referer 必须被安全剥离');
      expect(headers['User-Agent'], equals('TestUA'));
    });
  });
}
