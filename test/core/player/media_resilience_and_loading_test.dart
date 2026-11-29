import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/player/media_url_expiry_guard.dart';
import 'package:deepcloud_mobile/core/router/action/action_loading_overlay.dart';

void main() {
  group('MediaUrlExpiryGuard 短效签名直链过期预判测试', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1795945785 * 1000, isUtc: true);

    test('识别过期 douyinvod 十六进制时间戳与 byteimg x-expires', () {
      expect(
        MediaUrlExpiryGuard.isLikelyExpired(
          'https://v3-colds.douyinvod.com/e3b9e10ae3433d20a969c0125d3f4bd3/6b0811be/video/tos/cn/tos-cn-v-ecaa22/oIDPP4jTEQC8mi8B8Ixo0AziORaqIyEyqgvZt/#isVideo=true#',
          now: now,
        ),
        isTrue,
      );
      expect(
        MediaUrlExpiryGuard.isLikelyExpired(
          'https://v26-cold.douyinvod.com/a9d58b32461c7a80a9b9785f65bfe2d9/6b0c0f6a/video/tos/cn/tos-cn-v-ecaa22/oIDPP4jTEQC8mi8B8Ixo0AziORaqIyEyqgvZt/#isVideo=true#',
          now: now,
        ),
        isFalse,
      );
      expect(
        MediaUrlExpiryGuard.isLikelyExpired(
          'https://p6-heycan-sign.byteimg.com/tos-cn-i-3jr8j4ixpe/demo~tplv.image?rk3s=1&x-expires=1795687951&x-signature=abc#isVideo=true#',
          now: now,
        ),
        isTrue,
      );
      expect(
        MediaUrlExpiryGuard.isLikelyExpired(
          'https://cdn.example.com/movie/1080p.m3u8?id=123456',
          now: now,
        ),
        isFalse,
      );
    });
  });

  group('HikerHttpExecutor JS Cookie 重定向过盾自愈测试', () {
    test('收到 Set-Cookie + window.location.href 自跳挑战时自动携带新 Cookie 二次拉取真实页面', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      HybridCookieBridge.instance.clear();
      addTearDown(() {
        HybridCookieBridge.instance.clear();
        HttpOverrides.global = prevOverrides;
      });

      var hits = 0;
      final token = 'ok_${DateTime.now().microsecondsSinceEpoch}';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        hits++;
        final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        if (!cookie.contains('server_name_session=$token')) {
          req.response.headers.add(HttpHeaders.setCookieHeader, 'server_name_session=$token; Path=/');
          req.response.write(
            '<html><script> window.location.href = "${req.uri.path}"; </script></html>',
          );
        } else {
          req.response.write('<script>var player_aaaa={"url":"real_stream"}</script>');
        }
        await req.response.close();
      });

      final body = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: 'http://127.0.0.1:${server.port}/qkwplay/568269-7-1.html',
      );
      expect(hits, 2);
      expect(body, contains('player_aaaa'));
    });
  });

  group('ActionLoadingOverlay 持续加载与无误关页面测试', () {
    testWidgets('超过 3 秒不提前消失，且在目标页 push 后仍能精准移除遮罩不误关播放器', (tester) async {
      final overlay = ActionLoadingOverlay();
      late BuildContext rootCtx;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: Text('HOME'));
            },
          ),
        ),
      );

      overlay.show(rootCtx, message: '正在解析...');
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // 超过旧版 3 秒超时后，加载动画仍必须保持显示
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // 模拟播放器页面 push 到栈顶后再关闭遮罩，不能误关播放器页
      Navigator.of(rootCtx).push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('PLAYER_PAGE'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('PLAYER_PAGE'), findsOneWidget);

      overlay.close();
      await tester.pumpAndSettle();
      expect(find.text('PLAYER_PAGE'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });
}
