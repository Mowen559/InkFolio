import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/hiker_js_shims.dart';

Map<String, dynamic>? _safeMap(dynamic args) {
  if (args == null) return null;
  if (args is Map) return Map<String, dynamic>.from(args);
  if (args is String) {
    final s = args.trim();
    if (s.isEmpty) return null;
    try {
      final d = jsonDecode(s);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  return null;
}

void main() {
  group('HikerJsShims & NetworkBridge 验证码与会话信封回归测试', () {
    late JavascriptRuntime jsRuntime;

    setUp(() {
      jsRuntime = getJavascriptRuntime(xhr: false);
      // 挂载核心垫片
      jsRuntime.evaluate(HikerJsShims.getCookieAndFetchEnvelopeShim());
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('1. Cookie 管理垫片 (getCookie / setCookie) 正确合并与隔离', () {
      final js = '''
        (function() {
          // 初始为空
          var c0 = getCookie('https://www.zzztool.com/captcha.php');
          
          // 写入 PHPSESSID
          setCookie('https://www.zzztool.com/captcha.php', 'PHPSESSID=sess_123456; path=/; HttpOnly');
          var c1 = getCookie('https://www.zzztool.com/');
          
          // 再次写入 mac_verify，测试增量合并
          setCookie('https://www.zzztool.com/other', 'mac_verify=verified_token_abc; path=/');
          var c2 = getCookie('https://www.zzztool.com/search');
          
          // 测试不同域名隔离
          var cOther = getCookie('https://www.another-site.com/');

          return JSON.stringify({
            c0: c0,
            c1: c1,
            c2: c2,
            cOther: cOther
          });
        })();
      ''';

      final res = jsRuntime.evaluate(js);
      expect(res.isError, isFalse);
      final data = jsonDecode(res.stringResult) as Map<String, dynamic>;

      expect(data['c0'], equals(''));
      expect(data['c1'], contains('PHPSESSID=sess_123456'));
      expect(data['c1'], isNot(contains('path=/')));
      expect(data['c1'], isNot(contains('HttpOnly')));

      expect(data['c2'], contains('PHPSESSID=sess_123456'));
      expect(data['c2'], contains('mac_verify=verified_token_abc'));

      expect(data['cOther'], equals(''));
    });

    test('2. fetch(url, {withHeaders: true}) 信封格式规范化与解包能力', () {
      // 模拟 Native 通道返回包含 Set-Cookie 的标准信封
      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        final map = _safeMap(args);
        if (map == null) return '';
        final url = map['url'] as String;
        final withHeaders = map['withHeaders'] == true;

        if (withHeaders) {
          return jsonEncode({
            'statusCode': 200,
            'code': 200,
            'headers': {
              'Content-Type': 'application/json; charset=utf-8',
              'set-cookie': 'PHPSESSID=new_session_999; path=/',
            },
            'body': jsonEncode({'code': 1, 'msg': '验证成功'}),
            'url': url,
          });
        } else {
          return jsonEncode({'code': 1, 'msg': '普通返回'});
        }
      });

      final js = '''
        (function() {
          var r = fetch('https://www.zzztool.com/captcha.php?type=verify', {
            method: 'POST',
            withHeaders: true
          });
          
          // 1. 测试标准 JSON.parse(r) 方式解包 (海阔规则惯用方式)
          var ro = JSON.parse(r);
          var statusCode = ro.statusCode;
          var bodyStr = ro.body;
          var parsedBody = JSON.parse(bodyStr);
          var code = parsedBody.code;

          // 2. 测试自动更新的 CookieJar
          var updatedCookie = getCookie('https://www.zzztool.com/');

          return JSON.stringify({
            statusCode: statusCode,
            code: code,
            updatedCookie: updatedCookie,
            hasBody: typeof bodyStr === 'string'
          });
        })();
      ''';

      final res = jsRuntime.evaluate(js);
      expect(res.isError, isFalse);
      final data = jsonDecode(res.stringResult) as Map<String, dynamic>;

      expect(data['statusCode'], equals(200));
      expect(data['code'], equals(1));
      expect(data['updatedCookie'], contains('PHPSESSID=new_session_999'));
      expect(data['hasBody'], isTrue);
    });

    test('3. 完整闭环测试：枫叶影院验证码从图片拉取到验证通过全流程', () {
      String serverSession = 'init_sess_001';

      jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
        final map = _safeMap(args);
        if (map == null) return '';
        final url = map['url'] as String;
        final headers = map['headers'] as Map<String, dynamic>? ?? {};
        final withHeaders = map['withHeaders'] == true;

        if (url.contains('captcha.php?type=code')) {
          // 拉取验证码图片，信封返回并携带 Set-Cookie
          return jsonEncode({
            'statusCode': 200,
            'code': 200,
            'headers': {
              'Content-Type': 'image/png',
              'set-cookie': 'PHPSESSID=$serverSession; path=/',
            },
            'body': 'IMAGE_BYTES_PLACEHOLDER',
            'url': url,
          });
        }

        if (url.contains('captcha.php?type=verify')) {
          // 校验是否携带了合法的 Session Cookie
          final reqCookie = headers['Cookie']?.toString() ?? '';
          final hasValidSess = reqCookie.contains(serverSession);
          final bodyStr = map['body']?.toString() ?? '';
          final isCorrectCode = bodyStr.contains('check=cgct');

          if (hasValidSess && isCorrectCode) {
            return jsonEncode({
              'statusCode': 200,
              'code': 200,
              'headers': {
                'Content-Type': 'application/json',
                'set-cookie': 'mac_verify=token_passed_777; path=/',
              },
              'body': jsonEncode({'code': 1, 'msg': '验证通过'}),
              'url': url,
            });
          } else {
            return jsonEncode({
              'statusCode': 200,
              'code': 200,
              'headers': {'Content-Type': 'application/json'},
              'body': jsonEncode({'code': 0, 'msg': '验证码错误或Session丢失'}),
              'url': url,
            });
          }
        }

        return '';
      });

      // 执行完全等同于枫叶影院规则中的验证码业务流程
      final js = '''
        (function() {
          var h = 'https://www.zzztool.com';
          var imgUrl = h + '/captcha.php?type=code&r=0.967267';
          
          // 第一步：规则先 fetch 拉取图片并捕获 Session Cookie
          fetch(imgUrl, { headers: { 'User-Agent': 'TestUA' } });
          var initialCookie = getCookie(imgUrl);

          // 第二步：用户在输入框输入验证码 'cgct' 并点击验证
          var cod = 'cgct';
          var sess = String(getCookie(h + '/captcha.php') || getCookie(h + '/') || '');
          
          var r = fetch(h + '/captcha.php?type=verify', {
            body: 'check=' + encodeURIComponent(cod) + '&verify=' + encodeURIComponent(cod),
            method: 'POST',
            headers: {
              'User-Agent': 'TestUA',
              'Content-Type': 'application/x-www-form-urlencoded',
              'Referer': h + '/captcha.php?type=code'
            },
            withHeaders: true,
            timeout: 15000
          });

          // 第三步：规则中的解包逻辑 (100% 对齐原规则代码)
          var body = String(r || ''), sc = '';
          try {
            var ro = JSON.parse(body);
            body = ro.body || '';
            sc = (ro.headers && (ro.headers['Set-Cookie'] || ro.headers['set-cookie'])) || '';
            if (typeof sc !== 'string') sc = sc.join(' ; ');
          } catch(eH) {}

          var o = {};
          try { o = JSON.parse(body); } catch(eB) {}

          var resultToast = '';
          if (o.code == 1) {
            var ck = sess || '';
            var ms = String(sc).match(/mac_verify=[^;,\\s]+/);
            if (ms) ck = ck ? (ms[0] + '; ' + ck) : ms[0];
            resultToast = 'toast://验证成功，回上一页再搜一次';
          } else {
            resultToast = 'toast://验证没过：' + ((o && o.msg) || '重新看一张再试');
          }

          return JSON.stringify({
            initialCookie: initialCookie,
            sess: sess,
            parsedCode: o.code,
            resultToast: resultToast,
            sc: sc
          });
        })();
      ''';

      final res = jsRuntime.evaluate(js);
      expect(res.isError, isFalse);
      final data = jsonDecode(res.stringResult) as Map<String, dynamic>;

      expect(data['initialCookie'], contains('PHPSESSID=init_sess_001'));
      expect(data['sess'], contains('PHPSESSID=init_sess_001'));
      expect(data['parsedCode'], equals(1));
      expect(data['resultToast'], equals('toast://验证成功，回上一页再搜一次'));
      expect(data['sc'], contains('mac_verify=token_passed_777'));
    });
  });
}
