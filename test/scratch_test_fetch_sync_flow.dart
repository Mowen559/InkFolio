import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('打印 5744 字节的内容', () {
    final runtime = getJavascriptRuntime(xhr: false);

    runtime.onMessage('__native_fetch_sync', (dynamic args) {
      final map = args is String ? jsonDecode(args) : (args as Map);
      final url = map['url'].toString();
      final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : <String, dynamic>{};
      
      final List<String> curlArgs = ['-s', '-L', '--compressed'];
      headers.forEach((k, v) {
        curlArgs.addAll(['-H', '$k: $v']);
      });
      curlArgs.add(url);

      try {
        final res = Process.runSync('curl.exe', curlArgs, runInShell: true);
        if (res.exitCode == 0) {
          return res.stdout.toString();
        }
      } catch (e) {
        print('curl failed: $e');
      }
      return '';
    });

    final evalResult = runtime.evaluate('''
      var global = this;
      global.fetch = function(url, options) {
        options = options || {};
        var headers = options.headers || {};
        var ret = sendMessage('__native_fetch_sync', JSON.stringify({
          url: url,
          headers: headers
        }));
        return ret || '';
      };

      (function() {
        var base = "https://www.feihubook.com";
        var html = global.fetch(base + "/sort/xuanhuan/1/", {
          headers: {
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Referer": base + "/sort/xuanhuan/"
          }
        });
        return html.substring(0, 1000);
      })();
    ''');

    print('HTML PREVIEW:\n${evalResult.stringResult}');
    runtime.dispose();
  });
}
