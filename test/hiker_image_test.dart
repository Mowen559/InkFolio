import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  group('HikerImageUrl 海阔视界图片防盗链协议与清洗测试', () {
    test('1. 空 Referer 污染后缀自动剥离 (消除 404 报错)', () {
      const raw = 'https://img.ukuapi88.com/upload/vod/20261110-1/b23b5564daad6a7576a7815cd105fa51.jpg@Referer=';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, 'https://img.ukuapi88.com/upload/vod/20261110-1/b23b5564daad6a7576a7815cd105fa51.jpg');
      expect(parsed.headers?['Referer'], isNull);
      expect(parsed.headers?['User-Agent'], isNotEmpty);
    });

    test('2. 带域名的 Referer 与 User-Agent 自动提取为 HTTP 请求头', () {
      const raw = 'https://example.com/cover.jpg@Referer=https://api.example.com&User-Agent=Mozilla/5.0';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, 'https://example.com/cover.jpg');
      expect(parsed.headers, isNotNull);
      expect(parsed.headers!['Referer'], 'https://api.example.com');
      expect(parsed.headers!['User-Agent'], 'Mozilla/5.0');
    });

    test('3. JSON 格式的 @Headers 完整反序列化', () {
      const raw = 'https://example.com/pic.png@Headers={"Referer":"https://douban.com","Cookie":"uid=123"}';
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
      const raw = 'https://tva1.sinaimg.cn/large/007qIS7Mgy1ij6mnnzwtlj307f0ae74t.jpg';
      final parsed = HikerImageUrl.parse(raw);

      expect(parsed.url, raw);
      expect(parsed.headers?['Referer'], 'https://weibo.com/');
      expect(parsed.headers?['User-Agent'], isNotEmpty);
    });
  });
}
