import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/cookie_fetch_shim.dart';

void main() {
  test('getResCode strips ;get;UTF-8;{headers} options before lazy fetch',
      () {
    final seen = <String>[];
    final js = getJavascriptRuntime(xhr: false);
    addTearDown(() {
      try {
        js.dispose();
      } catch (_) {}
    });
    js.evaluate(HikerMicroKernelScript.build());
    js.evaluate(HikerCookieFetchShim.build());
    js.onMessage('__native_fetch_sync', (dynamic args) {
      final decoded = args is String ? jsonDecode(args) : args;
      final url = (decoded as Map)['url'].toString();
      seen.add(url);
      return '<html>ok:$url</html>';
    });

    js.evaluate('''
      global.MY_URL = 'https://missav.ws/cn/search/日本无码?page=1;get;UTF-8;{User-Agent@Mozilla/5.0 (Windows NT 10.0)}';
      global.__preloadedUrl = '';
      global.html = '';
    ''');
    final res = js.evaluate('getResCode()').stringResult;
    expect(seen, equals(['https://missav.ws/cn/search/日本无码?page=1']));
    expect(res, contains('https://missav.ws/cn/search/日本无码?page=1'));
  });
}
