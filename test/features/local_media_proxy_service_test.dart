import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_router.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';

void main() {
  group('LocalMediaProxyService 防盗链流媒体代理服务对齐测试', () {
    late LocalMediaProxyService proxy;

    setUp(() {
      proxy = LocalMediaProxyService.instance;
    });

    tearDown(() async {
      await proxy.stop();
    });

    test('0. 挑战域直连白名单只命中指定主机', () {
      expect(
        LocalMediaProxyService.isDirectPlayWhitelistedHost(
            'https://c.surrit.com/abc/index.m3u8?token=1'),
        isTrue,
      );
      expect(
        LocalMediaProxyService.isDirectPlayWhitelistedHost(
            'https://hls-pilot.youzidj.com/abc/master.m3u8'),
        isTrue,
      );
      expect(
        LocalMediaProxyService.isDirectPlayWhitelistedHost(
            'https://d.surrit.com/cover.jpg'),
        isFalse,
      );
      expect(
        LocalMediaProxyService.isDirectPlayWhitelistedHost(
            'https://cdn.example.com/x.m3u8'),
        isFalse,
      );
      expect(LocalMediaProxyService.isDirectPlayWhitelistedHost('not a url'), isFalse);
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

    test('4. 上游 302 跨节点重定向 M3U8 时，相对路径切片与密钥按重定向后真实边缘节点重写', () async {
      final dispatcher = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final edgeNode = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await dispatcher.close(force: true);
        await edgeNode.close(force: true);
      });

      final edgePort = edgeNode.port;
      final dispatcherPort = dispatcher.port;
      var wrongDispatcherTsHits = 0;

      dispatcher.listen((req) async {
        if (req.uri.path == '/vod/index.m3u8') {
          req.response.statusCode = HttpStatus.movedTemporarily;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:$edgePort/edge/hls/index.m3u8?token=ok',
          );
          await req.response.close();
        } else {
          wrongDispatcherTsHits++;
          req.response.statusCode = HttpStatus.ok;
          req.response.write('OK\n');
          await req.response.close();
        }
      });

      edgeNode.listen((req) async {
        if (req.uri.path == '/edge/hls/index.m3u8') {
          req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXT-X-VERSION:6\n#EXTINF:5.0,\nchunk_0.ts?sign=abc\n#EXT-X-ENDLIST\n');
          await req.response.close();
        } else if (req.uri.path == '/edge/hls/chunk_0.ts') {
          req.response.headers.contentType = ContentType('video', 'mp2t');
          req.response.add([0x47, 0x40, 0x00, 0x10, 0xAA, 0xBB]);
          await req.response.close();
        } else {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        }
      });

      final proxyPort = await proxy.start();
      final proxiedM3u8 = await proxy.buildProxyUrl('http://127.0.0.1:$dispatcherPort/vod/index.m3u8');

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final m3u8Res = await (await client.getUrl(Uri.parse(proxiedM3u8))).close();
      expect(m3u8Res.statusCode, HttpStatus.ok);
      final body = await m3u8Res.transform(utf8.decoder).join();

      expect(body, contains('http://127.0.0.1:$proxyPort/proxy?url=http%3A%2F%2F127.0.0.1%3A$edgePort%2Fedge%2Fhls%2Fchunk_0.ts%3Fsign%3Dabc'));
      expect(body, isNot(contains('$dispatcherPort')));

      final segProxyUrl = body.split('\n').map((l) => l.trim()).firstWhere((l) => l.startsWith('http://'));
      final segRes = await (await client.getUrl(Uri.parse(segProxyUrl))).close();
      final segBytes = await segRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(segBytes, equals([0x47, 0x40, 0x00, 0x10, 0xAA, 0xBB]));
      expect(wrongDispatcherTsHits, equals(0));
    });

    test('5. LocalMediaProxyRouter 快照保活系统代理并在双路竞速中自动区分限区直连与海外代理加速', () async {
      final router = LocalMediaProxyRouter(directHeadStart: const Duration(milliseconds: 20));
      router.captureOriginalSystemProxy({'HTTPS_PROXY': 'http://127.0.0.1:7897'});
      expect(router.resolveProxyDirective(Uri.parse('https://142.248.96.237:11302/a.ts')), 'PROXY 127.0.0.1:7897');
      expect(router.resolveProxyDirective(Uri.parse('http://127.0.0.1:19896/proxy')), 'DIRECT');

      // 场景 A：限区 CDN，代理 5ms 返回 403，直连 60ms 返回 200 -> 必须淘汰代理 403 并锁定直连
      final discardedA = <String>[];
      final resA = await router.openAdaptive<({int status, String tag})>(
        uri: Uri.parse('https://geo-only.example.com/index.m3u8'),
        open: ({required bool direct}) async {
          if (!direct) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            return (status: 403, tag: 'proxy-403');
          }
          await Future<void>.delayed(const Duration(milliseconds: 60));
          return (status: 200, tag: 'direct-200');
        },
        statusCodeOf: (r) => r.status,
        discardResponse: (r) => discardedA.add(r.tag),
      );
      expect(resA.response.tag, 'direct-200');
      expect(resA.usedProxy, isFalse);
      expect(router.getCachedUseProxy('geo-only.example.com'), isFalse);
      expect(discardedA, contains('proxy-403'));

      // 场景 B：海外慢直连 CDN，直连 180ms 才 200，代理 30ms 先 200 -> 代理胜出并锁定代理
      final discardedB = <String>[];
      final resB = await router.openAdaptive<({int status, String tag})>(
        uri: Uri.parse('https://142.248.96.237:11302/seg.ts'),
        open: ({required bool direct}) async {
          if (direct) {
            await Future<void>.delayed(const Duration(milliseconds: 180));
            return (status: 200, tag: 'direct-slow');
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return (status: 200, tag: 'proxy-fast');
        },
        statusCodeOf: (r) => r.status,
        discardResponse: (r) => discardedB.add(r.tag),
      );
      expect(resB.response.tag, 'proxy-fast');
      expect(resB.usedProxy, isTrue);
      expect(router.getCachedUseProxy('142.248.96.237'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(discardedB, contains('direct-slow'));
    });

    test('6. M3U8 请求屏蔽 Range 防 206 绕过重写且 mpv 禁配 reconnect_at_eof=1 防 EOF 死循环', () async {
      for (final isMobile in [false, true]) {
        final props = buildDeepCloudStreamingProperties(isMobile: isMobile);
        expect(props['demuxer-lavf-o'], isNot(contains('reconnect_at_eof')));
        expect(props['stream-lavf-o'], isNot(contains('reconnect_at_eof')));
      }

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => upstream.close(force: true));
      String? seenRange;
      upstream.listen((req) async {
        seenRange = req.headers.value(HttpHeaders.rangeHeader);
        // 即使上游强行返回 206 Partial Content，代理也必须完成 Master M3U8 相对路径重写
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        req.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\n3000k/hls/mixed.m3u8\n');
        await req.response.close();
      });

      final proxyPort = await proxy.start();
      final proxied = await proxy.buildProxyUrl('http://127.0.0.1:${upstream.port}/vod/index.m3u8');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(Uri.parse(proxied));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();

      expect(seenRange, isNull, reason: 'M3U8 请求不得向源站透传 Range');
      expect(res.statusCode, HttpStatus.ok);
      expect(res.headers.value(HttpHeaders.acceptRangesHeader), 'none');
      expect(
        body,
        contains('http://127.0.0.1:$proxyPort/proxy?url=http%3A%2F%2F127.0.0.1%3A${upstream.port}%2Fvod%2F3000k%2Fhls%2Fmixed.m3u8'),
      );
    });
  });
}
