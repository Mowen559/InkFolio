import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/cookie_fetch_shim.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';

void main() {
  group('Hiker 沙箱预取缓存、fetchCookie 与非可枚举原型回归测试', () {
    late JavascriptRuntime jsRuntime;

    setUp(() {
      jsRuntime = getJavascriptRuntime(xhr: false);
      jsRuntime.evaluate(HikerMicroKernelScript.build());
      jsRuntime.evaluate(HikerCookieFetchShim.build());
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('修改 MY_URL 后调用 request(MY_URL) 不会误返回旧 __preloadedUrl 的 global.html', () {
      final seenRequests = <String>[];
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        final decoded = args is String ? jsonDecode(args) : args;
        final url = (decoded as Map)['url'].toString();
        seenRequests.add(url);
        return jsonEncode({
          'statusCode': 200,
          'code': 200,
          'headers': {'content-type': 'text/html'},
          'body': '<html>mobile_fresh:$url</html>',
          'url': url,
        });
      });

      jsRuntime.evaluate('''
        global.MY_URL = 'https://www.example.com/item.html';
        global.__preloadedUrl = 'https://www.example.com/item.html';
        global.html = '<html>pc_old:https://www.example.com/item.html</html>';
      ''');

      final sameUrlRes = jsRuntime.evaluate("request('https://www.example.com/item.html')").stringResult;
      expect(sameUrlRes, '<html>pc_old:https://www.example.com/item.html</html>');
      expect(seenRequests, isEmpty);

      final mutatedRes = jsRuntime.evaluate('''
        (function() {
          MY_URL = 'https://m.example.com/item.html';
          return request(MY_URL);
        })()
      ''').stringResult;
      expect(mutatedRes, '<html>mobile_fresh:https://m.example.com/item.html</html>');
      expect(seenRequests, equals(['https://m.example.com/item.html']));
    });

    test('fetchCookie 返回合法 JSON 数组字符串且 Array.prototype 扩展不可枚举', () {
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) => jsonEncode({
            'statusCode': 200,
            'code': 200,
            'headers': {'set-cookie': 'csrfToken=abc123; Path=/'},
            'body': 'ok',
            'url': 'https://m.youku.com/',
          }));
      jsRuntime.onMessage('__native_getCookie', (_) => '');
      jsRuntime.onMessage('__native_setCookie', (_) => '');

      final res = jsRuntime.evaluate('''
        (function() {
          var ckArr = JSON.parse(fetchCookie('https://m.youku.com/'));
          var arr = ['a', 'b'];
          var keys = [];
          for (var k in arr) { keys.push(k); }
          return JSON.stringify({ cookie0: ckArr[0], keys: keys, atLast: arr.at(-1) });
        })()
      ''').stringResult;
      final parsed = jsonDecode(res) as Map<String, dynamic>;
      expect(parsed['cookie0'], contains('csrfToken=abc123'));
      expect(parsed['keys'], equals(['0', '1']));
      expect(parsed['atLast'], 'b');
    });

    test('resolveUserAgent 在 m.* 域且 fallbackUa 为 auto/system 时优先选用移动端 UA', () {
      expect(
        AppHttpClient.resolveUserAgent('auto', preferDesktopFallback: false),
        AppHttpClient.defaultUa,
      );
      expect(
        AppHttpClient.resolveUserAgent('system', preferDesktopFallback: false),
        AppHttpClient.defaultUa,
      );
      expect(
        AppHttpClient.resolveUserAgent('auto', preferDesktopFallback: true),
        AppHttpClient.defaultDesktopUa,
      );
    });
  });
}
