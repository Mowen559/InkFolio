import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  group('HikerImageUrl.parse 图片协议与防盗链解析测试', () {
    test('普通 HTTPS URL 自动注入默认浏览器 User-Agent', () {
      final parsed = HikerImageUrl.parse('https://img.example.com/poster.jpg');
      expect(parsed.url, 'https://img.example.com/poster.jpg');
      expect(parsed.headers?['User-Agent'], AppHttpClient.defaultUa);
    });

    test('协议相对路径 // 自动补全 https:', () {
      final parsed = HikerImageUrl.parse('//cdn.example.com/cover.webp');
      expect(parsed.url, 'https://cdn.example.com/cover.webp');
      expect(parsed.headers?['User-Agent'], AppHttpClient.defaultUa);
    });

    test('多 @ 串联 Header 解析且保护查询参数中的 &', () {
      const raw =
          'https://www.zzztool.com/captcha.php?type=code&r=0.123@User-Agent=CustomUA/1.0@Cookie=PHPSESSID=abc; foo=1@Referer=https://www.zzztool.com/?a=1&b=2';
      final parsed = HikerImageUrl.parse(raw);
      expect(parsed.url, 'https://www.zzztool.com/captcha.php?type=code&r=0.123');
      expect(parsed.headers?['User-Agent'], 'CustomUA/1.0');
      expect(parsed.headers?['Cookie'], 'PHPSESSID=abc; foo=1');
      expect(parsed.headers?['Referer'], 'https://www.zzztool.com/?a=1&b=2');
    });

    test('@Headers={...} JSON 格式解析', () {
      const raw =
          'https://img.example.com/a.jpg@Headers={"Referer":"https://ref.example.com/","X-Token":"xyz"}';
      final parsed = HikerImageUrl.parse(raw);
      expect(parsed.url, 'https://img.example.com/a.jpg');
      expect(parsed.headers?['Referer'], 'https://ref.example.com/');
      expect(parsed.headers?['X-Token'], 'xyz');
      expect(parsed.headers?['User-Agent'], AppHttpClient.defaultUa);
    });

    test('; {Referer@...&&User-Agent@...} 格式解析', () {
      const raw =
          'https://img.example.com/b.jpg;{Referer@https://site.example.com/&&User-Agent@MobileUA}';
      final parsed = HikerImageUrl.parse(raw);
      expect(parsed.url, 'https://img.example.com/b.jpg');
      expect(parsed.headers?['Referer'], 'https://site.example.com/');
      expect(parsed.headers?['User-Agent'], 'MobileUA');
    });

    test('CDN 缩略图后缀 @100w_100h.jpg 不被误截断', () {
      const raw = 'https://img.example.com/pic.jpg@100w_100h.jpg';
      final parsed = HikerImageUrl.parse(raw);
      expect(parsed.url, raw);
      expect(parsed.headers?['User-Agent'], AppHttpClient.defaultUa);
    });

    test('HTML 实体 &amp; 自动解码为 & 保护百度/聚合图床参数', () {
      const raw =
          'https://gimg0.baidu.com/gimg/app=2001&amp;n=0&amp;g=0n&amp;fmt=jpeg&amp;src=image.cadkssb.com/upload/vod/20260905-1/402ca99e8c22e22f3d61014821cc4423.webp';
      final parsed = HikerImageUrl.parse(raw);
      expect(
        parsed.url,
        'https://gimg0.baidu.com/gimg/app=2001&n=0&g=0n&fmt=jpeg&src=image.cadkssb.com/upload/vod/20260905-1/402ca99e8c22e22f3d61014821cc4423.webp',
      );
      expect(parsed.headers?['User-Agent'], AppHttpClient.defaultUa);
    });

    test('data:image/ 内联 Base64 原样保留且不注入 HTTP Header', () {
      const raw = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      final parsed = HikerImageUrl.parse(raw);
      expect(parsed.url, raw);
      expect(parsed.headers, isNull);
    });
  });
}
