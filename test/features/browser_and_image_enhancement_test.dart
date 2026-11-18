import 'dart:convert';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/browser/hiker_browser_service.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HeadlessMediaSniffer 逻辑增强与缺陷回归测试', () {
    test('1. resolveEffectiveUserAgent 严禁误用 Content-Type 兜底，严格遵循优先级', () {
      final uaWithOnlyContentType = HeadlessMediaSniffer.resolveEffectiveUserAgent(
        const {},
        const {'Content-Type': 'application/json'},
      );
      expect(uaWithOnlyContentType, equals(AppHttpClient.defaultUa));
      expect(uaWithOnlyContentType, isNot(equals('application/json')));

      final uaFromHeader = HeadlessMediaSniffer.resolveEffectiveUserAgent(
        const {},
        const {'User-Agent': 'CustomHeaderUA/1.0', 'Content-Type': 'text/html'},
      );
      expect(uaFromHeader, equals('CustomHeaderUA/1.0'));

      final uaFromOption = HeadlessMediaSniffer.resolveEffectiveUserAgent(
        const {'ua': 'OptionOverrideUA/2.0'},
        const {'User-Agent': 'CustomHeaderUA/1.0'},
      );
      expect(uaFromOption, equals('OptionOverrideUA/2.0'));
    });

    test('2. pickBestMediaStream 过滤广告与探针并优先选择主 HLS/高清正片，支持嵌套参数解包', () {
      final candidates = [
        'https://cdn.example.com/ads/preroll.mp4',
        'https://stats.example.com/speed_test/probe.mp4',
        'https://video.example.com/preview_sample.mp4',
        'https://player.example.com/embed?url=https%3A%2F%2Fhls.example.com%2Fvod%2F1080p%2Fmaster.m3u8',
        'https://cdn.example.com/normal/movie.mp4',
      ];
      final best = HeadlessMediaSniffer.pickBestMediaStream(candidates);
      expect(best, equals('https://hls.example.com/vod/1080p/master.m3u8'));

      final onlyAds = HeadlessMediaSniffer.pickBestMediaStream([
        'https://googleads.g.doubleclick.net/video/ad.mp4',
        'https://site.com/blank.mp4',
      ]);
      expect(onlyAds, isNull);
    });

    test('3. buildPlaybackHeaders 跨域自动剥离敏感凭据并补全 Referer 与 Origin，同域保留 Cookie', () {
      final crossOrigin = HeadlessMediaSniffer.buildPlaybackHeaders(
        streamUri: Uri.parse('https://cdn.other.com/live/index.m3u8'),
        pageUri: Uri.parse('https://www.source.com/watch/123'),
        baseHeaders: const {'Cookie': 'sid=secret', 'Authorization': 'Bearer x'},
        pageUrl: 'https://www.source.com/watch/123',
        cookie: 'web=abc',
      );
      expect(crossOrigin.containsKey('Cookie'), isFalse);
      expect(crossOrigin.containsKey('Authorization'), isFalse);
      expect(crossOrigin['Referer'], equals('https://www.source.com/'));
      expect(crossOrigin['Origin'], equals('https://www.source.com'));

      final sameOrigin = HeadlessMediaSniffer.buildPlaybackHeaders(
        streamUri: Uri.parse('https://www.source.com/hls/index.m3u8'),
        pageUri: Uri.parse('https://www.source.com/watch/123'),
        baseHeaders: const {},
        pageUrl: 'https://www.source.com/watch/123',
        cookie: 'web=abc',
      );
      expect(sameOrigin['Cookie'], equals('web=abc'));
      expect(sameOrigin['Referer'], equals('https://www.source.com/watch/123'));
      expect(sameOrigin.containsKey('Origin'), isFalse);
    });

    test('4. BrowserService 中立别名指向统一单例', () {
      expect(identical(BrowserService.instance, HikerBrowserService.instance), isTrue);
    });
  });

  group('ImageUrlResolver & ImageFallbackFetcher 逻辑增强与缺陷回归测试', () {
    setUp(() {
      HikerImageFallbackFetcher.instance.clearCache();
    });

    test('1. 知乎超清原图提纯严格保留原始扩展名 (.jpg / .png / .webp)', () {
      expect(
        ImageUrlSpec.promoteToUltraHd('https://pic1.zhimg.com/v2-abc123_b.jpg'),
        equals('https://pic1.zhimg.com/v2-abc123_r.jpg'),
      );
      expect(
        ImageUrlSpec.promoteToUltraHd('https://pic2.zhimg.com/v2-xyz_hd.png'),
        equals('https://pic2.zhimg.com/v2-xyz_r.png'),
      );
      expect(
        ImageUrlSpec.promoteToUltraHd('https://pic3.zhimg.com/v2-def_s.webp'),
        equals('https://pic3.zhimg.com/v2-def_r.webp'),
      );
    });

    test('2. applySmartHeaders 扩充主流防盗链图床且不覆盖显式 Referer', () {
      final iqiyi = ImageUrlSpec.applySmartHeaders('https://pic1.iqiyipic.com/cover.jpg', null);
      expect(iqiyi.headers['Referer'], equals('https://www.iqiyi.com/'));
      expect(iqiyi.guessedReferer, isTrue);

      final explicit = ImageUrlSpec.applySmartHeaders(
        'https://pic1.iqiyipic.com/cover.jpg',
        const {'Referer': 'https://custom.site/'},
      );
      expect(explicit.headers['Referer'], equals('https://custom.site/'));
      expect(explicit.guessedReferer, isFalse);
    });

    test('3. 真实 LRU 缓存淘汰与失败负缓存冷却守卫验证', () {
      final fetcher = HikerImageFallbackFetcher.instance;
      final sampleBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

      // 写满 maxCacheCount 条，再访问第 0 条提升为最近活跃，随后插入新条目应淘汰第 1 条而非第 0 条
      for (int i = 0; i < HikerImageFallbackFetcher.maxCacheCount; i++) {
        fetcher.putCache('https://img.example.com/$i.jpg', sampleBytes);
      }
      expect(fetcher.getCached('https://img.example.com/0.jpg'), isNotNull);
      fetcher.putCache('https://img.example.com/overflow.jpg', sampleBytes);

      expect(fetcher.getCached('https://img.example.com/0.jpg'), isNotNull);
      expect(fetcher.getCached('https://img.example.com/1.jpg'), isNull);
      expect(fetcher.cachedEntryCount, equals(HikerImageFallbackFetcher.maxCacheCount));

      // 失败冷却负缓存验证
      const badUrl = 'https://img.example.com/404.jpg';
      expect(fetcher.isInFailureCooldown(badUrl), isFalse);
      fetcher.markFailed(badUrl);
      expect(fetcher.isInFailureCooldown(badUrl), isTrue);
    });

    test('4. 魔数校验支持 ICO/SVG/JPEG/PNG 并严格熔断 HTML 盾页', () {
      expect(HikerImageFallbackFetcher.isValidImageBytes(Uint8List.fromList([0x00, 0x00, 0x01, 0x00])), isTrue);
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"></svg>')),
        ),
        isTrue,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('<!DOCTYPE html><html><body>Just a moment...</body></html>')),
        ),
        isFalse,
      );
    });
  });
}
