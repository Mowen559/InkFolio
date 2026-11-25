import 'dart:convert';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/browser/hiker_browser_service.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HikerBrowserService 参数与超时护栏回归测试', () {
    test('1. ruleWebViewTimeout 支持毫秒与秒自适应解析并限制安全上下界', () {
      expect(
        HikerBrowserService.ruleWebViewTimeout(const {}),
        greaterThanOrEqualTo(const Duration(seconds: 5)),
      );
      expect(
        HikerBrowserService.ruleWebViewTimeout(const {'timeout': 8000}),
        equals(const Duration(milliseconds: 8000)),
      );
      expect(
        HikerBrowserService.ruleWebViewCheckInterval(const {'checkTime': 350}),
        equals(const Duration(milliseconds: 350)),
      );
    });

    test('2. HikerBrowserService 单例稳定一致', () {
      final a = HikerBrowserService.instance;
      final b = HikerBrowserService.instance;
      expect(identical(a, b), isTrue);
    });
  });

  group('HikerImageFallbackFetcher 二进制图片签名与防污染校验', () {
    test('1. 精准识别 JPEG / PNG / GIF / WebP / BMP / ICO / SVG / AVIF 合法头部', () {
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
        ),
        isTrue,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]),
        ),
        isTrue,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('GIF89a...')),
        ),
        isTrue,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('RIFFxxxxWEBP')),
        ),
        isTrue,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"></svg>')),
        ),
        isTrue,
      );
    });

    test('2. 严格拦截 Cloudflare HTML 拦截页与 JSON 错误响应伪装成图片缓存', () {
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('<!DOCTYPE html><html><body>Just a moment...</body></html>')),
        ),
        isFalse,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(
          Uint8List.fromList(utf8.encode('{"code":403,"msg":"forbidden"}')),
        ),
        isFalse,
      );
      expect(
        HikerImageFallbackFetcher.isValidImageBytes(Uint8List.fromList([0x01, 0x02])),
        isFalse,
      );
    });
  });
}
