import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/hiker_js_shims.dart';

Map<String, dynamic> _map(dynamic args) {
  if (args is Map) return Map<String, dynamic>.from(args);
  if (args is String && args.trim().isNotEmpty) {
    final d = jsonDecode(args);
    if (d is Map) return Map<String, dynamic>.from(d);
  }
  return <String, dynamic>{};
}

void main() {
  group('海阔兼容网络垫片修复', () {
    late JavascriptRuntime jsRuntime;

    setUp(() {
      jsRuntime = getJavascriptRuntime(xhr: false);
      jsRuntime.evaluate(HikerJsShims.getCookieAndFetchEnvelopeShim());
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('JSON body 被错标为 x-www-form-urlencoded 时自动纠正为 application/json', () {
      Map<String, dynamic>? sent;
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        sent = _map(args);
        return jsonEncode({'code': 0, 'data': []});
      });
      final res = jsRuntime.evaluate('''
        (function () {
          return fetch('https://api.example.invalid/videos/getList', {
            method: 'POST',
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded;charset=utf-8'
            },
            body: '{"length":20,"page":1}'
          });
        })();
      ''');
      expect(res.isError, isFalse);
      final headers = Map<String, dynamic>.from(sent!['headers'] as Map);
      expect(headers['Content-Type'], equals('application/json;charset=utf-8'));
    });

    test('非 JSON 表单 body 保持原 Content-Type 不被误改', () {
      Map<String, dynamic>? sent;
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        sent = _map(args);
        return jsonEncode({'code': 0});
      });
      jsRuntime.evaluate('''
        fetch('https://api.example.invalid/form', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/x-www-form-urlencoded;charset=utf-8'
          },
          body: 'a=1&b=2'
        });
      ''');
      final headers = Map<String, dynamic>.from(sent!['headers'] as Map);
      expect(headers['Content-Type'],
          equals('application/x-www-form-urlencoded;charset=utf-8'));
    });

    test('显式旧 Cookie 不覆盖 CookieJar，发送前合并新 Set-Cookie 值', () {
      Map<String, dynamic>? sent;
      final nativeSetCalls = <String>[];
      jsRuntime.onMessage('__native_getCookie', (dynamic args) {
        return 'eden_play_vid=new_token; session=fresh';
      });
      jsRuntime.onMessage('__native_setCookie', (dynamic args) {
        nativeSetCalls.add('$args');
        return true;
      });
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        sent = _map(args);
        return jsonEncode({'code': 0});
      });
      final res = jsRuntime.evaluate('''
        (function () {
          fetch('https://cdn.example.com/media/vid/master.m3u8', {
            headers: {
              'User-Agent': 'UA',
              'Cookie': 'eden_play_vid=old_token; keep=1'
            }
          });
        })();
      ''');
      expect(res.isError, isFalse);
      final headers = Map<String, dynamic>.from(sent!['headers'] as Map);
      final cookie = '${headers['Cookie']}';
      expect(cookie, contains('eden_play_vid=new_token'));
      expect(cookie, isNot(contains('old_token')));
      expect(cookie, contains('session=fresh'));
      expect(cookie, contains('keep=1'));
      expect(nativeSetCalls.where((e) => e.contains('old_token')), isEmpty);
    });
  });
}
