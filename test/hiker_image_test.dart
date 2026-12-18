import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  group('HikerImageUrl 海阔视界图片防盗链协议与清洗测试', () {
    test('1. 空 Referer 污染后缀自动剥离 (消除 404 报错)', () {
      const raw =
          'https://img.ukuapi88.com/upload/vod/20261110-1/b23b5564daad6a7576a7815cd105fa51.jpg@Referer=';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url,
          'https://img.ukuapi88.com/upload/vod/20261110-1/b23b5564daad6a7576a7815cd105fa51.jpg');
      expect(parsed.headers?['Referer'], isNull);
      expect(parsed.headers?['User-Agent'], isNotEmpty);
    });

    test('2. 带域名的 Referer 与 User-Agent 自动提取为 HTTP 请求头', () {
      const raw =
          'https://example.com/cover.jpg@Referer=https://api.example.com&User-Agent=Mozilla/5.0';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, 'https://example.com/cover.jpg');
      expect(parsed.headers, isNotNull);
      expect(parsed.headers!['Referer'], 'https://api.example.com');
      expect(parsed.headers!['User-Agent'], 'Mozilla/5.0');
    });

    test('3. JSON 格式的 @Headers 完整反序列化', () {
      const raw =
          'https://example.com/pic.png@Headers={"Referer":"https://douban.com","Cookie":"uid=123"}';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, 'https://example.com/pic.png');
      expect(parsed.headers, isNotNull);
      expect(parsed.headers!['Referer'], 'https://douban.com');
      expect(parsed.headers!['Cookie'], 'uid=123');
    });

    test('4. 无 @ 的普通图片 URL 纯净透传并默认注入 UA', () {
      const raw = 'https://example.com/normal.webp';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, 'https://example.com/normal.webp');
      expect(parsed.headers?['User-Agent'], isNotEmpty);
    });

    test('5. 微博/新浪等已知防盗链图床自动注入 Referer 消除 403 报错', () {
      const raw =
          'https://tva1.sinaimg.cn/large/007qIS7Mgy1ij6mnnzwtlj307f0ae74t.jpg';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, raw);
      expect(parsed.headers?['Referer'], 'https://weibo.com/');
      expect(parsed.headers?['User-Agent'], isNotEmpty);
      expect(parsed.hasExplicitReferer, isFalse);
    });

    test('6. 兼容尾随 #noHistory# 与 ;get;utf-8;{Referer@...} 协议解析', () {
      const raw1 =
          'https://cdn.example.com/a.jpg;{Referer@https://site.example.com/}#noHistory#';
      final parsed1 = HikerImageUrl.parse(raw1);
      expect(parsed1.url, 'https://cdn.example.com/a.jpg');
      expect(parsed1.headers?['Referer'], 'https://site.example.com/');
      expect(parsed1.hasExplicitReferer, isTrue);

      const raw2 =
          'https://cdn.example.com/b.webp;get;utf-8;{Referer@https://portal.example.com/}';
      final parsed2 = HikerImageUrl.parse(raw2);
      expect(parsed2.url, 'https://cdn.example.com/b.webp');
      expect(parsed2.headers?['Referer'], 'https://portal.example.com/');
      expect(parsed2.hasExplicitReferer, isTrue);
    });

    test('7. 防盗链候选头生成覆盖同源 Referer、去 Referer 裸连与显式 Referer 锁定', () {
      final unknownCandidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
        'https://img.unknown-vod.test/poster/1.jpg',
        null,
      );
      expect(unknownCandidates.length, 2);
      expect(unknownCandidates[0].containsKey('Referer'), isFalse);
      expect(unknownCandidates[0]['Accept'], contains('image/'));
      expect(unknownCandidates[1]['Referer'], 'https://img.unknown-vod.test/');

      final guessedCandidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
        'https://tva1.sinaimg.cn/large/demo.jpg',
        const {'Referer': 'https://weibo.com/'},
      );
      expect(guessedCandidates[0]['Referer'], 'https://weibo.com/');
      expect(
          guessedCandidates
              .any((h) => h['Referer'] == 'https://tva1.sinaimg.cn/'),
          isTrue);
      expect(guessedCandidates.any((h) => !h.containsKey('Referer')), isTrue);

      final explicitCandidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
        'https://img.custom.test/a.jpg',
        const {'Referer': 'https://locked.custom.test/'},
        explicitReferer: true,
      );
      expect(explicitCandidates.length, 1);
      expect(explicitCandidates[0]['Referer'], 'https://locked.custom.test/');
    });

    test('8. 图床请求自动携带 HybridCookieBridge 域名 Cookie 与过盾 UA', () {
      HybridCookieBridge.instance.clear();
      addTearDown(HybridCookieBridge.instance.clear);
      HybridCookieBridge.instance
          .saveCookie('img.cf-protected.test', 'cf_clearance=cf_img_ok');
      HybridCookieBridge.instance
          .saveHostUa('img.cf-protected.test', 'CustomShieldUA/1.0');

      final smart = HikerImageUrl.applySmartHeaders(
          'https://img.cf-protected.test/cover.jpg', null);
      expect(smart.headers['Cookie'], 'cf_clearance=cf_img_ok');
      expect(smart.headers['User-Agent'], 'CustomShieldUA/1.0');
    });

    test('9. 规范化 https://// 多斜杠图床 URL（如哔哩搜索 //i0.hdslb.com 拼接结果）并保留防盗链规则', () {
      final parsed = HikerImageUrl.parse(
          'https:////i0.hdslb.com/bfs/archive/abc.jpg@Referer=');
      expect(parsed.url, 'https://i0.hdslb.com/bfs/archive/abc.jpg');
      expect(parsed.explicitNoReferer, isTrue);

      final parsedHttp =
          HikerImageUrl.parse('http:///cdn.example.com/poster.jpg');
      expect(parsedHttp.url, 'http://cdn.example.com/poster.jpg');
    });

    test('10. 丢弃 Hiker 导航地址作为备用或显式 Referer', () {
      const imageUrl = 'https://img.comic.example/page.webp';
      const pageUrl = 'hiker://page/frameLoad?rule=阅动漫';
      final parsed = HikerImageUrl.parse(
        imageUrl,
        fallbackReferer: pageUrl,
      );
      expect(parsed.headers?['Referer'], isNull);

      final explicit = HikerImageUrl.parse('$imageUrl@Referer=$pageUrl');
      expect(explicit.hasExplicitReferer, isFalse);
      expect(explicit.headers?['Referer'], isNull);

      final duplicateReferers = HikerImageUrl.applySmartHeaders(
        imageUrl,
        const {
          'referer': pageUrl,
          'Referer': 'https://valid.comic.example/source',
        },
        explicitNoReferer: true,
      ).headers;
      expect(
        duplicateReferers.keys
            .where((key) => key.toLowerCase() == 'referer')
            .length,
        1,
      );
      expect(
        duplicateReferers['Referer'],
        'https://valid.comic.example/source',
      );

      final candidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
        imageUrl,
        const {'Referer': pageUrl},
        explicitReferer: true,
        fallbackReferer: pageUrl,
      );
      expect(
        candidates.every((headers) {
          final value = headers['Referer'];
          return value == null ||
              value.startsWith('http://') ||
              value.startsWith('https://');
        }),
        isTrue,
      );
      expect(
        candidates.any(
          (headers) => headers['Referer'] == 'https://img.comic.example/',
        ),
        isTrue,
      );
    });
  });
}
