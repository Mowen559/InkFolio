import 'dart:convert';
import 'dart:io';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/mobile_sync_http_transport.dart';
import 'package:deepcloud_mobile/core/engine/rule_execution_diagnostics.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/network/response_charset_decoder.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 允许测试内访问本地 loopback HttpServer（解除 Flutter test 默认 400 拦截器）
  HttpOverrides.global = null;

  group('移动端全机型兼容性根治：纯 Dart 零 curl 同步传输与持久化目录测试', () {
    late HttpServer server;
    late String baseUrl;
    late Directory tempRoot;

    setUp(() async {
      MobileSyncHttpTransport.resetCircuitBreaker();
      HybridCookieBridge.instance.clear();
      tempRoot = Directory.systemTemp.createTempSync('mobile_compat_test_');
      HybridCookieBridge.persistentCookieDirectory =
          '${tempRoot.path}${Platform.pathSeparator}cookies';

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';

      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/login') {
          req.response.headers.add(HttpHeaders.setCookieHeader, 'session_id=mobile_ok_888; Path=/');
          req.response.headers.set('X-Server-Tag', 'pure-dart');
          req.response.write(jsonEncode({
            'ok': true,
            'method': req.method,
            'customHeader': req.headers.value('X-Custom-Header'),
          }));
          await req.response.close();
          return;
        }
        if (path == '/profile') {
          req.response.write(jsonEncode({
            'cookie': req.headers.value(HttpHeaders.cookieHeader) ?? '',
            'ua': req.headers.value(HttpHeaders.userAgentHeader) ?? '',
          }));
          await req.response.close();
          return;
        }
        if (path == '/echo-post') {
          final bodyText = await utf8.decoder.bind(req).join();
          req.response.write(jsonEncode({
            'method': req.method,
            'contentType': req.headers.value(HttpHeaders.contentTypeHeader) ?? '',
            'body': bodyText,
            'referer': req.headers.value(HttpHeaders.refererHeader) ?? '',
          }));
          await req.response.close();
          return;
        }
        if (path == '/jump') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(HttpHeaders.locationHeader, '$baseUrl/final');
          await req.response.close();
          return;
        }
        if (path == '/final') {
          req.response.write('FINAL_LANDING_OK');
          await req.response.close();
          return;
        }
        if (path == '/bin') {
          req.response.add([0xDE, 0xAD, 0xBE, 0xEF]);
          await req.response.close();
          return;
        }
        if (path == '/gbk-header') {
          req.response.headers.set(HttpHeaders.contentTypeHeader, 'text/html; charset=gbk');
          req.response.add(gbk.encode('<title>星际传奇</title><a class="item">第一集高清</a>'));
          await req.response.close();
          return;
        }
        if (path == '/gbk-raw') {
          // 刻意不带 Content-Type charset，检验自动探测与回退解码能力
          req.response.add(gbk.encode('<html><meta charset="gb2312"><body>中文老站正常解析</body></html>'));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      EngineFileSystemBridge.setPersistentRootDirectory(null);
      HybridCookieBridge.persistentCookieDirectory = null;
      HybridCookieBridge.instance.clear();
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    test('1. 纯 Dart 通道支持 withHeaders 信封、Set-Cookie 自动回写及后续请求自动携带 Cookie', () async {
      final loginRaw = await MobileSyncHttpTransport.execute(
        rawUrl: '$baseUrl/login',
        headers: {'X-Custom-Header': 'compat-v1'},
        withHeaders: true,
        ruleTitle: 'CompatRule',
      );
      final envelope = jsonDecode(loginRaw) as Map<String, dynamic>;
      expect(envelope['statusCode'], 200);
      expect((envelope['headers'] as Map)['x-server-tag'], 'pure-dart');
      final loginBody = jsonDecode(envelope['body'] as String) as Map<String, dynamic>;
      expect(loginBody['customHeader'], 'compat-v1');

      // 第二次请求不传 Cookie，验证 HybridCookieBridge 自动注入上一步捕获的 session_id
      final profileRaw = await MobileSyncHttpTransport.execute(
        rawUrl: '$baseUrl/profile',
        ruleTitle: 'CompatRule',
      );
      final profile = jsonDecode(profileRaw) as Map<String, dynamic>;
      expect(profile['cookie'], contains('session_id=mobile_ok_888'));
    });

    test('2. 支持 POST 请求体、海阔内联头语法、redirect: false 与 toHex: true', () async {
      final postRaw = await MobileSyncHttpTransport.execute(
        rawUrl: '$baseUrl/echo-post;post;utf-8;{Referer@https://ref.example.com/}',
        body: {'k': 'v1', 'page': '2'},
      );
      final postJson = jsonDecode(postRaw) as Map<String, dynamic>;
      expect(postJson['method'], 'POST');
      expect(postJson['referer'], 'https://ref.example.com/');
      expect(postJson['body'], contains('k=v1'));
      expect(postJson['body'], contains('page=2'));

      // redirect: false 必须停在 302 并返回 Location
      final noRedirectRaw = await MobileSyncHttpTransport.execute(
        rawUrl: '$baseUrl/jump',
        followRedirects: false,
        withHeaders: true,
      );
      final noRedirectEnv = jsonDecode(noRedirectRaw) as Map<String, dynamic>;
      expect(noRedirectEnv['statusCode'], 302);
      expect((noRedirectEnv['headers'] as Map)['location'], '$baseUrl/final');

      // 默认跟随重定向直达最终正文
      final followed = await MobileSyncHttpTransport.execute(rawUrl: '$baseUrl/jump');
      expect(followed, 'FINAL_LANDING_OK');

      // toHex: true 返回十六进制字节
      final hex = await MobileSyncHttpTransport.execute(rawUrl: '$baseUrl/bin', toHex: true);
      expect(hex, 'deadbeef');
    });

    test('3. HikerIsolateRunner 沙箱内通过纯 Dart 宿主同步通道执行 request()/withHeaders/redirect:false', () async {
      final rule = HikerRule(
        id: 'mobile_compat_isolate_rule',
        title: '移动端纯Dart兼容测试',
        url: 'hiker://empty',
        findRule: '''js:
          var r1 = JSON.parse(request("$baseUrl/login", {withHeaders: true, headers: {"X-Custom-Header": "from-qjs"}}));
          var r2 = JSON.parse(request("$baseUrl/profile"));
          var r3 = JSON.parse(request("$baseUrl/jump", {redirect: false, withHeaders: true}));
          var h4 = request("$baseUrl/bin", {toHex: true});
          setResult([
            { title: "login:" + r1.statusCode + ":" + JSON.parse(r1.body).customHeader, url: "hiker://empty" },
            { title: "cookie:" + (r2.cookie.indexOf("session_id=mobile_ok_888") >= 0), url: "hiker://empty" },
            { title: "redir:" + r3.statusCode + ":" + r3.headers.location, url: "hiker://empty" },
            { title: "hex:" + h4, url: "hiker://empty" }
          ]);
        ''',
      );

      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: 'hiker://empty',
      );
      expect(items.length, 4);
      expect(items[0].title, 'login:200:from-qjs');
      expect(items[1].title, 'cookie:true');
      expect(items[2].title, 'redir:302:$baseUrl/final');
      expect(items[3].title, 'hex:deadbeef');
    });

    test('4. 持久化沙箱目录优先落盘并兼容旧临时目录回读，CookieJar 写入持久目录', () {
      final persistentDir = '${tempRoot.path}${Platform.pathSeparator}persistent_files';
      EngineFileSystemBridge.setPersistentRootDirectory(persistentDir);

      final target = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/js/demo.js');
      expect(target, isNotNull);
      expect(target!.path.startsWith(persistentDir), isTrue);

      // 模拟旧版本遗留在 systemTemp 的文件可被无损回读
      final legacyRel = 'rules/legacy_compat_${DateTime.now().millisecondsSinceEpoch}.txt';
      final legacyFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files${Platform.pathSeparator}${legacyRel.replaceAll('/', Platform.pathSeparator)}',
      );
      legacyFile.parent.createSync(recursive: true);
      legacyFile.writeAsStringSync('legacy-payload');
      try {
        final readable = EngineFileSystemBridge.resolveReadableHikerFile('hiker://files/$legacyRel');
        expect(readable?.existsSync(), isTrue);
        expect(readable?.readAsStringSync(), 'legacy-payload');
      } finally {
        if (legacyFile.existsSync()) legacyFile.deleteSync();
      }

      // CookieJar 应写入持久目录而非临时目录
      HybridCookieBridge.instance.saveCookie('persist.example.com', 'k=v99');
      final jarFile = File(
        '${tempRoot.path}${Platform.pathSeparator}cookies${Platform.pathSeparator}deepcloud_cookie_h_persist.example.com.txt',
      );
      expect(jarFile.existsSync(), isTrue);
    });

    test('5. 极端无限递归与语法错误必须安全捕获返回友好错误卡片，绝不触发 SIGSEGV 闪退', () async {
      final recursionRule = HikerRule(
        id: 'mobile_stack_overflow_guard_rule',
        title: '递归防爆测试',
        url: 'hiker://empty',
        findRule: '''js:
          function infiniteBoom(n) { return infiniteBoom(n + 1); }
          infiniteBoom(0);
        ''',
      );

      final items1 = await HikerIsolateRunner.execute(
        rule: recursionRule,
        currentUrl: 'hiker://empty',
      );
      expect(items1, isNotEmpty);
      expect(items1.first.title, contains('规则执行异常'));
      expect(
        '${items1.first.title} ${items1.first.desc ?? ''}'.toLowerCase(),
        anyOf(contains('stack'), contains('overflow'), contains('recursion')),
      );

      final syntaxErrRule = HikerRule(
        id: 'mobile_syntax_error_guard_rule',
        title: '语法错误防卡死测试',
        url: 'hiker://empty',
        findRule: 'js: return {{{ invalid_syntax;',
      );

      final watch = Stopwatch()..start();
      final items2 = await HikerIsolateRunner.execute(
        rule: syntaxErrRule,
        currentUrl: 'hiker://empty',
      );
      watch.stop();
      expect(items2, isNotEmpty);
      expect(items2.first.title, contains('规则执行异常'));
      // 语法错误应即时返回，绝不等待 12 秒超时
      expect(watch.elapsed.inSeconds, lessThan(8));
    });

    test(r'6. preRule 中调用 require() 与 $.require() 必须正常工作且绝不自递归溢出', () async {
      final preRuleWithRequire = HikerRule(
        id: 'mobile_prerule_require_order_test',
        title: 'preRule模块加载顺序验证',
        url: 'hiker://empty',
        preRule: '''js:
          var mod = require('hiker://page/helper');
          var mod2 = \$.require('hiker://page/helper');
          putMyVar('pre_mod_val', (mod && mod.tag ? mod.tag : 'none') + '|' + (mod2 && mod2.tag ? mod2.tag : 'none'));
        ''',
        pages: jsonEncode([
          {
            'name': 'helper',
            'path': 'helper',
            'rule': 'js: \$.exports = { tag: "LOADED_OK" };',
          }
        ]),
        findRule: '''js:
          setResult([{ title: getMyVar('pre_mod_val', 'MISS'), url: 'hiker://empty' }]);
        ''',
      );

      final items = await HikerIsolateRunner.execute(
        rule: preRuleWithRequire,
        currentUrl: 'hiker://empty',
      );
      expect(items, isNotEmpty);
      expect(items.first.title, 'LOADED_OK|LOADED_OK');
    });

    test('7. GBK / GB2312 响应自动识别解码（显式头、Meta、无声明字节自动回退及 URL ;get;gbk）', () async {
      // 1. 纯字节无声明自动回退 GBK
      final pureGbkBytes = gbk.encode('墨海云笈全机型兼容中文测试');
      final decoded = ResponseCharsetDecoder.decodeWithInfo(pureGbkBytes);
      expect(decoded.text, '墨海云笈全机型兼容中文测试');
      expect(decoded.charset, 'gbk-auto');

      // 2. 真实 HTTP Server 返回 charset=gbk 与 <meta charset="gb2312">
      final html1 = await MobileSyncHttpTransport.execute(rawUrl: '$baseUrl/gbk-header');
      expect(html1, contains('星际传奇'));
      expect(html1, contains('第一集高清'));

      final html2 = await MobileSyncHttpTransport.execute(rawUrl: '$baseUrl/gbk-raw;get;gb2312');
      expect(html2, contains('中文老站正常解析'));

      // 3. 在 HikerIsolateRunner 沙箱中直接用中文正则抓取 GBK 页面
      final gbkRule = HikerRule(
        id: 'mobile_gbk_rule_test',
        title: 'GBK老站兼容验证',
        url: 'hiker://empty',
        findRule: '''js:
          var h = request("$baseUrl/gbk-header");
          var m = h.match(/<title>(.*?)<\\/title>/);
          setResult([{ title: m ? m[1] : 'MISS', url: 'hiker://empty' }]);
        ''',
      );
      final items = await HikerIsolateRunner.execute(rule: gbkRule, currentUrl: 'hiker://empty');
      expect(items, isNotEmpty);
      expect(items.first.title, '星际传奇');
    });

    test('8. 规则执行与网络异常跨 Isolate 透传至 RuleExecutionDiagnostics 诊断日志服务', () async {
      RuleExecutionDiagnostics.clear();

      // 触发 404 状态码采集
      await MobileSyncHttpTransport.execute(
        rawUrl: '$baseUrl/not-found-404',
        ruleTitle: 'DiagRule',
      );

      final diagRule = HikerRule(
        id: 'diag_rule_test',
        title: 'DiagRule',
        url: 'hiker://empty',
        findRule: '''js:
          log('诊断测试：开始拉取列表');
          setResult([{ title: 'ok', url: 'hiker://empty' }]);
        ''',
      );
      await HikerIsolateRunner.execute(rule: diagRule, currentUrl: 'hiker://empty');

      final exported = RuleExecutionDiagnostics.exportPlainText(ruleTitle: 'DiagRule');
      expect(exported, contains('404'));
      expect(exported, contains('诊断测试：开始拉取列表'));
    });
  });
}
