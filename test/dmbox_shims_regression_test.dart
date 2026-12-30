import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/cookie_fetch_shim.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_io_file_shim_script.dart';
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

    test('fetch 显式携带 headers 时不复用预取 Challenge HTML，必须发真实网络请求', () {
      final seenRequests = <String>[];
      final seenUa = <String>[];
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        final decoded = args is String ? jsonDecode(args) : args;
        final map = decoded as Map;
        final url = map['url'].toString();
        seenRequests.add(url);
        seenUa.add((map['headers'] as Map?)?['User-Agent']?.toString() ?? '');
        return '<html>fresh-with-ua:$url</html>';
      });

      jsRuntime.evaluate('''
        global.MY_URL = 'https://huangguoac.com/video/4584/';
        global.__preloadedUrl = 'https://huangguoac.com/video/4584/';
        global.html = '<html>正在检查您的浏览器 __bg/verify</html>';
      ''');

      final res = jsRuntime.evaluate('''
        fetch('https://huangguoac.com/video/4584/', { headers: { 'User-Agent': 'MobileUA' } })
      ''').stringResult;
      expect(res, '<html>fresh-with-ua:https://huangguoac.com/video/4584/</html>');
      expect(seenRequests, equals(['https://huangguoac.com/video/4584/']));
      expect(seenUa, equals(['MobileUA']));

      // 无自定义 headers 的裸 GET 仍复用预取结果
      final cached = jsRuntime.evaluate("fetch('https://huangguoac.com/video/4584/')").stringResult;
      expect(cached, '<html>正在检查您的浏览器 __bg/verify</html>');
      expect(seenRequests.length, 1);
    });

    test('MY_URL 带 ##1 占位时 getResCode 复用预取 HTML，切换后懒拉取干净 URL', () {
      final seenRequests = <String>[];
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        final decoded = args is String ? jsonDecode(args) : args;
        final url = (decoded as Map)['url'].toString();
        seenRequests.add(url);
        return '<html>lazy:$url</html>';
      });

      jsRuntime.evaluate('''
        global.MY_URL = 'https://huangguoac.com##1';
        global.__preloadedUrl = 'https://huangguoac.com';
        global.html = '<html>prefetched-cards</html>';
      ''');
      expect(
        jsRuntime.evaluate('getResCode()').stringResult,
        '<html>prefetched-cards</html>',
      );
      expect(seenRequests, isEmpty);

      final switched = jsRuntime.evaluate('''
        (function() {
          MY_URL = 'https://huangguoac.com/api/list?page=2##1';
          return getResCode();
        })()
      ''').stringResult;
      expect(switched, '<html>lazy:https://huangguoac.com/api/list?page=2</html>');
      expect(seenRequests, equals(['https://huangguoac.com/api/list?page=2']));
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

    test('getPath 保留目录尾斜杠且 java.io.File.getParent/renameTo 与 BufferedReader.read 正常工作', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('dmbox_io_');
      addTearDown(() async => tmpRoot.delete(recursive: true));
      final danmuDir = Directory('${tmpRoot.path}/cache/danmu');
      await danmuDir.create(recursive: true);
      final srcFile = File('${danmuDir.path}/YK_from_dm盒子.xml');
      await srcFile.writeAsString('<?xml version="1.0" encoding="UTF-8"?><i><d p="1,1,25,16777215,0">孟川</d></i>');

      EngineFileSystemBridge.registerChannels(
        jsRuntime,
        ruleFilesDirectory: tmpRoot.path,
        isDisposed: () => false,
      );
      jsRuntime.evaluate('''
        var _rawSend = sendMessage;
        global.sendMessage = sendMessage = function(ch, payload) {
          var s = (typeof payload === 'string') ? payload.trim() : '';
          var encoded = (s.startsWith('{') && s.endsWith('}')) || (s.startsWith('[') && s.endsWith(']'))
              ? payload
              : JSON.stringify(payload !== undefined ? payload : '');
          return _rawSend(ch, encoded);
        };
      ''');
      jsRuntime.evaluate(HikerJavaIoFileShimScript.build());
      jsRuntime.evaluate('''
        global.java.lang = global.java.lang || {};
        global.java.lang.StringBuilder = function() { this._s = ''; };
        global.java.lang.StringBuilder.prototype.append = function(v, o, l) {
          if (arguments.length >= 3 && v && typeof v.length === 'number') {
            var out = '';
            for (var i = (o || 0); i < Math.min(v.length, (o || 0) + (l || 0)); i++) {
              out += String.fromCharCode(v[i] & 0xffff);
            }
            this._s += out;
            return this;
          }
          this._s += String(v == null ? '' : v);
          return this;
        };
        global.java.lang.StringBuilder.prototype.toString = function() { return this._s; };
      ''');
      jsRuntime.evaluate(HikerJavaIoFileShimScript.build());

      final escapedSrc = jsonEncode(srcFile.path.replaceAll('\\', '/'));
      final rawDir = jsonEncode('${danmuDir.path.replaceAll('\\', '/')}/');
      final evalRes = jsRuntime.evaluate('''
        (function() {
          var dirUri = sendMessage('__native_getPath', $rawDir);
          var f = new java.io.File($escapedSrc);
          var br = new java.io.BufferedReader(new java.io.FileReader(f));
          var sb = new java.lang.StringBuilder();
          var buf = new Uint16Array(8);
          var n;
          while ((n = br.read(buf)) !== -1) sb.append(buf, 0, n);
          br.close();
          var parent = f.getParent();
          var targetPath = parent + '/YK_107_第107期\\t我叫孟三竖.xml';
          var renamed = f.renameTo(new java.io.File(targetPath));
          return JSON.stringify({
            dirEndsWithSlash: String(dirUri).endsWith('/'),
            parent: parent,
            renamed: renamed,
            readXml: sb.toString()
          });
        })()
      ''');
      expect(evalRes.isError, isFalse, reason: evalRes.stringResult);
      final res = jsonDecode(evalRes.stringResult) as Map<String, dynamic>;
      expect(res['dirEndsWithSlash'], isTrue);
      expect(res['renamed'], isTrue);
      expect(res['readXml'], contains('<d p="1,1,25,16777215,0">孟川</d>'));
      expect(await srcFile.exists(), isFalse);
      expect(await File('${danmuDir.path}/YK_107_第107期 我叫孟三竖.xml').exists(), isTrue);
    });
  });
}
