import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/mobile_sync_http_transport.dart';
import 'package:deepcloud_mobile/core/network/http_redirect_executor.dart';

void main() {
  group('HttpRedirectExecutor 安全重定向 Cookie/Authorization 保全回归测试', () {
    test('1. shouldPreserveCredentials 准确区分同主机升级、同根域、跨外域与 HTTPS 降级', () {
      // 同主机 http -> https 升级（典型如 B 站 http://api.bilibili.com -> https://api.bilibili.com）必须保留凭据
      expect(
        HttpRedirectExecutor.shouldPreserveCredentials(
          Uri.parse('http://api.bilibili.com/x/player/playurl'),
          Uri.parse('https://api.bilibili.com/x/player/playurl'),
        ),
        isTrue,
      );
      // 同根域子域跳转（如 m.bilibili.com -> api.bilibili.com）保留凭据
      expect(
        HttpRedirectExecutor.shouldPreserveCredentials(
          Uri.parse('https://m.bilibili.com/video/1'),
          Uri.parse('https://api.bilibili.com/x/player/playurl'),
        ),
        isTrue,
      );
      // 跨不同第三方根域必须剥离凭据防泄露
      expect(
        HttpRedirectExecutor.shouldPreserveCredentials(
          Uri.parse('https://api.bilibili.com/x/player/playurl'),
          Uri.parse('https://evil.example.com/steal'),
        ),
        isFalse,
      );
      // 双段公共后缀（.com.cn）下不同站点不可误判同根域
      expect(
        HttpRedirectExecutor.shouldPreserveCredentials(
          Uri.parse('https://a.site1.com.cn/x'),
          Uri.parse('https://b.site2.com.cn/y'),
        ),
        isFalse,
      );
      // 公网 https -> http 降级必须剥离凭据防明文泄露
      expect(
        HttpRedirectExecutor.shouldPreserveCredentials(
          Uri.parse('https://api.bilibili.com/a'),
          Uri.parse('http://api.bilibili.com/b'),
        ),
        isFalse,
      );
    });

    test('2. HikerHttpExecutor 与 MobileSyncHttpTransport 在 301/302 重定向中完整保留 Cookie 并累积 Set-Cookie', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      final seenCookies = <String, String>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final cookie = req.headers.value('cookie') ?? '';
        seenCookies[req.uri.path] = cookie;
        if (req.uri.path == '/hop1') {
          req.response.statusCode = HttpStatus.movedPermanently;
          req.response.headers.add(HttpHeaders.setCookieHeader, 'hop_token=ok; Path=/');
          req.response.headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:${server.port}/final');
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('content-type', 'application/json');
        req.response.write(jsonEncode({'cookie': cookie}));
        await req.response.close();
      });

      try {
        final startUrl = 'http://127.0.0.1:${server.port}/hop1';
        const headers = {
          'Cookie': 'SESSDATA=demo_session_1080p',
          'Referer': 'https://www.bilibili.com',
        };

        final raw1 = await HikerHttpExecutor.instance.executeFetch(rawUrl: startUrl, headers: headers);
        final body1 = jsonDecode(raw1) as Map<String, dynamic>;
        expect(body1['cookie'].toString(), contains('SESSDATA=demo_session_1080p'));
        expect(body1['cookie'].toString(), contains('hop_token=ok'));

        final raw2 = await MobileSyncHttpTransport.execute(rawUrl: startUrl, headers: headers);
        final body2 = jsonDecode(raw2) as Map<String, dynamic>;
        expect(body2['cookie'].toString(), contains('SESSDATA=demo_session_1080p'));
        expect(body2['cookie'].toString(), contains('hop_token=ok'));
      } finally {
        await server.close(force: true);
        HttpOverrides.global = prevOverrides;
      }
    });
  });
}
