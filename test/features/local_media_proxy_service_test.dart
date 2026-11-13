import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';

void main() {
  group('LocalMediaProxyService 防盗链流媒体代理服务对齐测试', () {
    late LocalMediaProxyService proxy;

    setUp(() {
      proxy = LocalMediaProxyService.instance;
    });

    tearDown(() async {
      await proxy.stop();
    });

    test('1. 海阔 URL DSL 多种 Header 格式解析', () {
      // 格式 A: 海阔标准 Key@Value&&Key2@Value2
      const urlA = 'https://stream.example.com/live.m3u8;{Referer@https://myreferer.com&&User-Agent@HikerApp/8.81}';
      final parsedA = proxy.parseHikerUrl(urlA);
      expect(parsedA.key, equals('https://stream.example.com/live.m3u8'));
      expect(parsedA.value['Referer'], equals('https://myreferer.com'));
      expect(parsedA.value['User-Agent'], equals('HikerApp/8.81'));

      // 格式 B: JSON 格式
      const urlB = 'https://stream.example.com/video.mp4;{"Referer":"https://jsonreferer.com","Cookie":"token=123"}';
      final parsedB = proxy.parseHikerUrl(urlB);
      expect(parsedB.key, equals('https://stream.example.com/video.mp4'));
      expect(parsedB.value['Referer'], equals('https://jsonreferer.com'));
      expect(parsedB.value['Cookie'], equals('token=123'));

      // 格式 C: 无 Header 普通 URL
      const urlC = 'https://stream.example.com/plain.m3u8';
      final parsedC = proxy.parseHikerUrl(urlC);
      expect(parsedC.key, equals('https://stream.example.com/plain.m3u8'));
      expect(parsedC.value.isEmpty, isTrue);
    });

    test('2. 本地代理服务启动与 buildProxyUrl 生成', () async {
      final port = await proxy.start();
      expect(port, greaterThan(0));
      expect(proxy.isRunning, isTrue);

      const raw = 'https://stream.example.com/live.m3u8;{Referer@https://source.com}';
      final localUrl = await proxy.buildProxyUrl(raw, forLan: false);
      expect(localUrl, contains('127.0.0.1:$port/proxy'));
      expect(localUrl, contains('url=https%3A%2F%2Fstream.example.com%2Flive.m3u8'));
      expect(localUrl, contains('headers='));

      final lanUrl = await proxy.buildProxyUrl(raw, forLan: true);
      expect(lanUrl, isNot(contains('127.0.0.1')));
      expect(lanUrl, contains('/proxy?url='));
    });

    test('3. 本地代理服务器真实 M3U8 播放列表动态重写与 Headers 继承', () async {
      // 启动一个模拟上游 HTTP 服务器
      final mockUpstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final upstreamPort = mockUpstream.port;

      // 验证收到的 Headers
      String receivedReferer = '';
      String receivedUserAgent = '';

      mockUpstream.listen((request) async {
        receivedReferer = request.headers.value('referer') ?? '';
        receivedUserAgent = request.headers.value('user-agent') ?? '';

        if (request.uri.path == '/playlist.m3u8') {
          final m3u8 = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXTINF:9.009,
segment_0.ts
#EXTINF:9.009,
http://cdn.example.com/segment_1.ts
#EXT-X-ENDLIST
''';
          request.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          request.response.write(m3u8);
          await request.response.close();
        } else if (request.uri.path == '/segment_0.ts') {
          request.response.headers.contentType = ContentType('video', 'mp2t');
          request.response.add([1, 2, 3, 4]);
          await request.response.close();
        } else {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        }
      });

      // 启动本地流媒体代理
      final proxyPort = await proxy.start();

      // 构建带防盗链 Headers 的播放地址
      final rawVideoUrl = 'http://127.0.0.1:$upstreamPort/playlist.m3u8;{Referer@https://anti-leech.com&&User-Agent@DeepCloud-Player/1.0}';
      final proxiedUrl = await proxy.buildProxyUrl(rawVideoUrl, forLan: false);

      // 客户端向代理服务器发起请求
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse(proxiedUrl));
      final res = await req.close();

      expect(res.statusCode, equals(HttpStatus.ok));
      expect(res.headers.contentType?.mimeType, equals('application/vnd.apple.mpegurl'));

      final rewrittenBody = await res.transform(utf8.decoder).join();

      // 验证上游服务器确实收到了被注入的防盗链 Headers
      expect(receivedReferer, equals('https://anti-leech.com'));
      expect(receivedUserAgent, equals('DeepCloud-Player/1.0'));

      // 验证 M3U8 中的相对 TS 分片、绝对 TS 分片以及 Key URI 是否都被重写为了通过代理的 URL
      expect(rewrittenBody, contains('http://127.0.0.1:$proxyPort/proxy?url=http%3A%2F%2F127.0.0.1%3A$upstreamPort%2Fenc.key'));
      expect(rewrittenBody, contains('http://127.0.0.1:$proxyPort/proxy?url=http%3A%2F%2F127.0.0.1%3A$upstreamPort%2Fsegment_0.ts'));
      expect(rewrittenBody, contains('http://127.0.0.1:$proxyPort/proxy?url=http%3A%2F%2Fcdn.example.com%2Fsegment_1.ts'));

      await mockUpstream.close(force: true);
    });
  });
}
