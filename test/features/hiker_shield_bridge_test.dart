import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/hiker_browser_service.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late String baseUrl;

  setUpAll(() async {
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://${server.address.address}:${server.port}';

    server.listen((HttpRequest req) async {
      final path = req.uri.path;
      if (path == '/shield-check') {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        final ck = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        req.response.statusCode =
            (ck.contains('cf_clearance=ok999') && ua == 'ShieldWebViewUA/120.0')
                ? 200
                : 403;
        req.response.write('UA=$ua|CK=$ck');
      } else {
        req.response.statusCode = 200;
        req.response.write('OK');
      }
      await req.response.close();
    });
  });

  tearDownAll(() async {
    HybridCookieBridge.instance.clear();
    await server.close(force: true);
  });

  setUp(() {
    HybridCookieBridge.instance.clear();
  });

  group('海阔过盾基础设施专项测试 (executeWebRule + Cookie/UA强绑定 + HttpOnly穿透)', () {
    test('1. HybridCookieBridge 域名级 UA 绑定支持精确域名与同根域子域名复用', () {
      HybridCookieBridge.instance.saveHostUa(
        'www.shield-demo.test',
        'CustomWebViewUA/99.0',
      );
      expect(
        HybridCookieBridge.instance.getBoundUaForHost('www.shield-demo.test'),
        'CustomWebViewUA/99.0',
      );
      expect(
        HybridCookieBridge.instance.getBoundUaForHost('m.shield-demo.test'),
        'CustomWebViewUA/99.0',
      );
      expect(
        HybridCookieBridge.instance.getBoundUaForHost('other-site.test'),
        isNull,
      );
    });

    test('2. HikerHttpExecutor 自动联动 Cookie + 绑定 UA 过盾，且尊重显式 UA 覆盖', () async {
      final host = server.address.address;
      HybridCookieBridge.instance.saveCookie(host, 'cf_clearance=ok999; sid=abc');
      HybridCookieBridge.instance.saveHostUa(host, 'ShieldWebViewUA/120.0');

      final passed = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/shield-check',
        withStatusCode: true,
        fallbackUa: 'RuleFallbackUA/1.0',
      );
      expect(passed, contains('"statusCode":200'));
      expect(passed, contains('UA=ShieldWebViewUA/120.0'));
      expect(passed, contains('cf_clearance=ok999'));

      final explicitOverride = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/shield-check',
        headers: {'User-Agent': 'ExplicitUA/2.0'},
        withStatusCode: true,
      );
      expect(explicitOverride, contains('"statusCode":403'));
      expect(explicitOverride, contains('UA=ExplicitUA/2.0'));
    });

    test('3. HikerBrowserService.ruleWebViewCheckInterval 正确解析并钳制 checkTime', () {
      expect(
        HikerBrowserService.ruleWebViewCheckInterval({}).inMilliseconds,
        250,
      );
      expect(
        HikerBrowserService.ruleWebViewCheckInterval({'checkTime': 120})
            .inMilliseconds,
        120,
      );
      expect(
        HikerBrowserService.ruleWebViewCheckInterval({'checkTime': 10})
            .inMilliseconds,
        50,
      );
      expect(
        HikerBrowserService.ruleWebViewCheckInterval({'checkTime': 99999})
            .inMilliseconds,
        5000,
      );
    });

    test('4. HikerIsolateRunner 端到端: executeWebRule(ewr) 透传全选项 + getCookie/setCookie 跨 Isolate 穿透', () async {
      final capturedCalls = <Map<String, dynamic>>[];
      HybridCookieBridge.instance.saveCookie(
        'duse.example.test',
        'cf_clearance=httponly_token_42; PHPSESSID=xyz',
      );

      final rule = HikerRule(
        id: 'shield_bridge_test',
        title: '过盾穿透实测规则',
        url: baseUrl,
        findRule: '''js:
        var ck = getCookie('https://duse.example.test/vod/1');
        setCookie('$baseUrl/shield-check', 'cf_clearance=ok999');
        var r1 = executeWebRule('https://duse.example.test/challenge', 'document.title', {
          checkTime: 150,
          jsLoadingInject: true,
          referer: 'https://duse.example.test/',
          isRedirect: false,
          timeout: 8000
        });
        var r2 = ewr('https://duse.example.test/fn', function() { return 'fn_ok'; }, { checkTime: 300 });
        setResult([{
          title: ck + ' || ' + r1 + ' || ' + r2,
          url: 'hiker://empty'
        }]);
        ''',
      );

      final runner = HikerIsolateRunner(
        rule: rule,
        webViewFetcher: (url, options) async {
          capturedCalls.add({'url': url, 'options': options});
          return 'WEB_RES_${capturedCalls.length}';
        },
      );

      try {
        await runner.initSandbox(currentUrl: baseUrl);
        final items = await runner.executeHome();
        expect(items, isNotEmpty);
        final title = items.first.title;
        expect(title, contains('cf_clearance=httponly_token_42'));
        expect(title, contains('WEB_RES_1'));
        expect(title, contains('WEB_RES_2'));

        expect(capturedCalls.length, 2);
        final firstOpts = capturedCalls[0]['options'] as Map<String, dynamic>;
        expect(firstOpts['checkJs'], 'document.title');
        expect(firstOpts['checkTime'], 150);
        expect(firstOpts['jsLoadingInject'], true);
        expect(firstOpts['referer'], 'https://duse.example.test/');
        expect(firstOpts['isRedirect'], false);
        expect(firstOpts['isWebRule'], true);

        final secondOpts = capturedCalls[1]['options'] as Map<String, dynamic>;
        expect(secondOpts['checkJs'].toString(), contains('fn_ok'));
        expect(secondOpts['isWebRule'], true);
        expect(secondOpts['checkTime'], 300);

        final syncedToHost = HybridCookieBridge.instance
            .getMergedCookieForHost(server.address.address);
        expect(syncedToHost, contains('cf_clearance=ok999'));
      } finally {
        runner.dispose();
      }
    });

    test('5. 验证 AppHttpClient.resolveUserAgent 别名归一化与桌面平台智能兜底', () {
      expect(AppHttpClient.resolveUserAgent('mobile'), equals(AppHttpClient.defaultUa));
      expect(AppHttpClient.resolveUserAgent('Mobile_UA'), equals(AppHttpClient.defaultUa));
      expect(AppHttpClient.resolveUserAgent('android'), equals(AppHttpClient.defaultUa));
      expect(AppHttpClient.resolveUserAgent('pc'), equals(AppHttpClient.defaultDesktopUa));
      expect(AppHttpClient.resolveUserAgent('desktop'), equals(AppHttpClient.defaultDesktopUa));
      expect(AppHttpClient.resolveUserAgent('custom-ua-string/1.0'), equals('custom-ua-string/1.0'));
      expect(AppHttpClient.resolveUserAgent('', preferDesktopFallback: true), equals(AppHttpClient.defaultDesktopUa));
    });

    test('6. 验证 HikerNetworkBridge.normalizeCaptchaUrl 提纯与非 GET/资源接口根域自愈', () {
      // 常见海阔协议与修饰符提纯
      expect(
        HikerNetworkBridge.normalizeCaptchaUrl('captcha://https://www.quickvod.cc/type/1.html'),
        equals('https://www.quickvod.cc/type/1.html'),
      );
      expect(
        HikerNetworkBridge.normalizeCaptchaUrl('hiker://empty##https://www.quickvod.cc/vod/123.html#autoCache#'),
        equals('https://www.quickvod.cc/vod/123.html'),
      );
      expect(
        HikerNetworkBridge.normalizeCaptchaUrl('https://www.quickvod.cc/type/1.html;get;utf-8;{Referer@https://...}'),
        equals('https://www.quickvod.cc/type/1.html'),
      );
      // POST 或非页面 API/验证码接口自动回退至源站根域
      expect(
        HikerNetworkBridge.normalizeCaptchaUrl('https://www.quickvod.cc/captcha.php?type=verify', method: 'POST'),
        equals('https://www.quickvod.cc/'),
      );
      expect(
        HikerNetworkBridge.normalizeCaptchaUrl('https://www.quickvod.cc/api/verify.php'),
        equals('https://www.quickvod.cc/'),
      );
    });
  });
}
