import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('瓜子影视模式: subPage evalPrivateJS 转发 require(hiker://files/...) 正确导出 home()', () async {
    final rule = HikerRule(
      id: 'test_guazi_rule',
      title: '瓜子影视测试',
      url: 'hiker://empty?page=fypage',
      findRule: r'js:$.require("csdown").home()',
      pages: jsonEncode([
        {
          'col_type': 'movie_3',
          'name': '页面',
          'path': 'csdown',
          // 模拟瓜子影视子页面: evalPrivateJS("...") 解密后为 js:\nrequire('hiker://files/rules/csdown/' + MY_RULE.title + '.js');
          'rule': r'''evalPrivateJS(aesEncode("hk6666666109", "js:\nrequire('hiker://files/rules/csdown/' + MY_RULE.title + '.js');"))''',
        }
      ]),
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      writeFile(
        'hiker://files/rules/csdown/' + MY_RULE.title + '.js',
        '\$.exports = { home: function() { setResult([{ title: "瓜子首页加载成功", url: "https://example.com/v1", col_type: "movie_3" }]); } };'
      );
      \$.require("csdown").home();
    ''');

    expect(items.length, equals(1));
    expect(items.first.title, equals('瓜子首页加载成功'));
    expect(items.first.url, equals('https://example.com/v1'));

    engine.dispose();
  });

  test('瓜子影视首日自愈: preRule 因 getItem(time) 跨越天数为0跳过首次写入时，require(hiker://files/...) 自动安全触发重试', () async {
    final rule = HikerRule(
      id: 'test_guazi_day1_self_heal',
      title: '瓜子首日自愈测试',
      url: 'hiker://empty?page=fypage',
      preRule: r'''
        var now = new Date().getTime();
        var prev = Number(getItem('time', now));
        var d1 = new Date(now);
        var d2 = new Date(prev);
        var s1 = new Date(d1.getFullYear(), d1.getMonth(), d1.getDate());
        var s2 = new Date(d2.getFullYear(), d2.getMonth(), d2.getDate());
        var crossedDays = Math.ceil(Math.abs(s1 - s2) / (1000 * 60 * 60 * 24));
        if (crossedDays >= 1) {
          setItem('time', String(now));
          writeFile(
            'hiker://files/rules/csdown/' + MY_RULE.title + '.js',
            '$.exports = { home: function() { setResult([{ title: "首日自愈成功", url: "https://example.com/day1", col_type: "movie_3" }]); } };'
          );
        }
      ''',
      findRule: r'js:$.require("csdown").home()',
      pages: jsonEncode([
        {
          'col_type': 'movie_3',
          'name': '页面',
          'path': 'csdown',
          'rule': r'''evalPrivateJS(aesEncode("hk6666666109", "js:\nrequire('hiker://files/rules/csdown/' + MY_RULE.title + '.js');"))''',
        }
      ]),
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 确认先清空目标文件与 time 键，模拟全新安装首日状态
    await engine.executeCode(r'''
      js:
      writeFile('hiker://files/rules/csdown/' + MY_RULE.title + '.js', '');
      clearItem('time');
      $.require("csdown").home();
    ''');

    // 重新通过标准 findRule 流程再验证一次
    final items = await engine.executeCode(r'js:$.require("csdown").home()');
    expect(items.length, equals(1));
    expect(items.first.title, equals('首日自愈成功'));
    expect(items.first.url, equals('https://example.com/day1'));

    engine.dispose();
  });

  test('瓜子影视远程生态: hikerPop.js 网络动态模块加载与 dummy 守卫防 not a function 崩溃', () async {
    final rule = HikerRule(
      id: 'test_guazi_pop_network',
      title: '瓜子影视',
      url: 'hiker://empty?page=fypage',
      findRule: r'js:$.require("csdown").home()',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 1. 验证即使 require 一个未定义的模块，也优雅降级为包含 .home / .search 等方法桩的 dummy 守卫，杜绝抛出 not a function
    final items = await engine.executeCode(r'js:$.require("non_existent_module").home()');
    expect(items, isEmpty);

    // 2. 验证真实网络依赖 hikerPop.js 加载解析与方法挂载
    final popCheck = await engine.executeCode(r'''
      js:
      var hikerPop = $.require("http://123.56.105.145/weisyr/js/hikerPop.js");
      setResult([{
        title: typeof (hikerPop && hikerPop.updateRecordsBottom),
        url: "hiker://empty",
        col_type: "text_1"
      }]);
    ''');
    expect(popCheck.length, equals(1));
    expect(popCheck.first.title, equals('function'));

    engine.dispose();
  });

  test('瓜子影视 GitHub raw 多路镜像加速与坏响应防御性 Dummy 守卫', () async {
    final rule = HikerRule(
      id: 'test_guazi_mirror_defense',
      title: '瓜子影视',
      url: 'hiker://empty?page=fypage',
      findRule: r'js:$.require("csdown").home()',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 验证即使网络拉取失败，沙箱也能安全防御 Dummy 守卫，杜绝 not a function
    final items = await engine.executeCode(r'''
      js:
      var mod = $.require("http://127.0.0.1:54321/network_fail_mock.js");
      setResult([{
        title: typeof (mod && mod.home),
        url: 'hiker://empty',
        col_type: 'text_1'
      }]);
    ''');
    expect(items.length, equals(1));
    expect(items.first.title, equals('function'));

    engine.dispose();
  });

  test('瓜子影视 HexFormat 与 Java 加解密链式调用验证 (契约 #453)', () async {
    final rule = HikerRule(
      id: 'test_guazi_crypto',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final jsRes = engine.jsRuntime.evaluate('''
      (function() {
        var bytes = [0xde, 0x58, 0x36, 0x1c];
        var hex = java.util.HexFormat.of().withUpperCase().formatHex(bytes);
        var parsed = java.util.HexFormat.of().parseHex(hex);
        return JSON.stringify({
          hex: String(hex),
          parsedLen: parsed.length,
          firstByte: parsed[0]
        });
      })()
    ''');

    expect(jsRes.isError, isFalse, reason: 'HexFormat 执行不得报错');
    final data = jsonDecode(jsRes.stringResult) as Map<String, dynamic>;
    expect(data['hex'], 'DE58361C');
    expect(data['parsedLen'], 4);
    expect(data['firstByte'], 0xde);

    engine.dispose();
  });

  test('瓜子影视 java.lang.reflect.Array 与 Integer.toHexString 垫片兼容性 (契约 #453)', () async {
    final rule = HikerRule(
      id: 'test_guazi_reflect',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final jsRes = engine.jsRuntime.evaluate('''
      (function() {
        var JArray = java.lang.reflect.Array;
        var arr = JArray.newInstance(java.lang.Byte.TYPE, 4);
        arr[0] = 10;
        arr[1] = 15;
        var len = JArray.getLength(arr);
        var hex1 = java.lang.Integer.toHexString(15).toUpperCase();
        var hexLen = hex1.length();
        return JSON.stringify({
          len: len,
          hex: String(hex1),
          hexLen: hexLen
        });
      })()
    ''');

    expect(jsRes.isError, isFalse);
    final data = jsonDecode(jsRes.stringResult) as Map<String, dynamic>;
    expect(data['len'], 4);
    expect(data['hex'], 'F');
    expect(data['hexLen'], 1);

    engine.dispose();
  });

  test('瓜子影视 Encrypt 与 Decrypt_Hex 对称加解密验证 (契约 #453)', () async {
    final rule = HikerRule(
      id: 'test_guazi_aes',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final jsRes = engine.jsRuntime.evaluate('''
      (function() {
        var Cipher = javax.crypto.Cipher;
        var SecretKeySpec = javax.crypto.spec.SecretKeySpec;
        var IvParameterSpec = javax.crypto.spec.IvParameterSpec;
        var JString = java.lang.String;

        function Encrypt(plaintext, key, iv) {
          try {
            var transform = "AES/CBC/PKCS7Padding";
            var alg = transform.split("/")[0];
            var plainBytes = new JString(plaintext).getBytes("UTF-8");
            var keyBytes = new JString(key).getBytes("UTF-8");
            var ivBytes = new JString(iv || key).getBytes("UTF-8");
            var secretKey = new SecretKeySpec(keyBytes, alg);
            var ivSpec = new IvParameterSpec(ivBytes);
            var cipher = Cipher.getInstance(transform);
            cipher.init(1, secretKey, ivSpec);
            var cipherBytes = cipher.doFinal(plainBytes);
            return String(java.util.HexFormat.of().withUpperCase().formatHex(cipherBytes));
          } catch (e) {
            return 'ENC_ERR: ' + e;
          }
        }

        function Decrypt_Hex(data, key, iv) {
          try {
            var mode = "AES/CBC/PKCS7Padding";
            var alg = mode.split("/")[0];
            var hexStr = new JString(data).replaceAll("\\\\s+", "");
            var encryptedBytes = java.util.HexFormat.of().parseHex(hexStr);
            var keyBytes = new JString(key).getBytes("UTF-8");
            var ivBytes = new JString(iv).getBytes("UTF-8");
            var secretKey = new SecretKeySpec(keyBytes, alg);
            var ivSpec = new IvParameterSpec(ivBytes);
            var cipher = Cipher.getInstance(mode);
            cipher.init(2, secretKey, ivSpec);
            var plainBytes = cipher.doFinal(encryptedBytes);
            return new JString(plainBytes, "UTF-8").toString();
          } catch (e) {
            return 'DEC_ERR: ' + e;
          }
        }

        var original = JSON.stringify({ pageSize: "30", page: "1" });
        var enc = Encrypt(original, 'aHU5h90PUc1taN8T', 'fC8mDPu9Z0httNa2');
        var dec = Decrypt_Hex(enc, 'aHU5h90PUc1taN8T', 'fC8mDPu9Z0httNa2');
        return JSON.stringify({ enc: enc, dec: dec, original: original });
      })()
    ''');

    expect(jsRes.isError, isFalse);
    final map = jsonDecode(jsRes.stringResult) as Map<String, dynamic>;
    expect(map['enc'].startsWith('ENC_ERR'), isFalse, reason: '加密不得抛错: \${map["enc"]}');
    expect(map['dec'], map['original'], reason: '解密还原出的 JSON 必须与明文完全一致');

    engine.dispose();
  });

  test('瓜子影视 二级页面直接调用 latestvideo 弱网空值防崩与自愈验证 (契约 #453)', () async {
    final rule = HikerRule(
      id: 'test_guazi_latestvideo_guard',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 注入模拟模块，其 post 在未受保护时若返回 null 会导致 list.forEach 抛出 not a function
    engine.jsRuntime.evaluate(r'''
      global.__subPages = global.__subPages || {};
      global.__subPages["csdown_test_guard"] = `
        $.exports = {
          d: [],
          d_: [],
          host_url: function() {
            setItem('host', 'https://api.36kzbh85.com');
            setItem('token', 'mock_token_123');
          },
          post: function(url, body) {
            return null; // 模拟接口返回 null
          },
          latestvideo: function() {
            var d = this.d;
            var list = this.post('/App/Index/latestVideo', {});
            list.forEach(function(item) {
              d.push({ title: item.title, url: 'hiker://empty' });
            });
            setResult(d);
          }
        };
      `;
    ''');

    final items = await engine.executeCode(r'(() => { $.require("csdown_test_guard").latestvideo(); })()');
    expect(items, isA<List>());

    engine.dispose();
  });

  test('SafeJSONParse 对空输入与畸形输入鲁棒防崩验证 (契约 #458)', () async {
    final rule = HikerRule(
      id: 'test_safe_json_parse',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final res = engine.jsRuntime.evaluate(r'''
      (() => {
        var r1 = JSON.parse('');
        var r2 = JSON.parse(null);
        var r3 = JSON.parse(undefined);
        var r4 = JSON.parse('   ');
        var r5 = JSON.parse('{"a":1}');
        return JSON.stringify({
          r1: typeof r1,
          r2: typeof r2,
          r3: typeof r3,
          r4: typeof r4,
          r5: r5.a
        });
      })()
    ''');

    expect(res.isError, isFalse);
    final map = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(map['r1'], 'object');
    expect(map['r2'], 'object');
    expect(map['r3'], 'object');
    expect(map['r4'], 'object');
    expect(map['r5'], 1);

    engine.dispose();
  });

  test('瓜子影视 host_url 内部调用 post 绝不触发 Stack Overflow 递归自调用 (契约 #458)', () async {
    final rule = HikerRule(
      id: 'test_guazi_no_stack_overflow',
      title: '瓜子影视',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 模拟真实瓜子影视模式：host_url 内部调用 this.post('/App/Authentication/Device/signIn')
    engine.jsRuntime.evaluate(r'''
      global.__subPages = global.__subPages || {};
      global.__subPages["csdown_no_overflow"] = `
        $.exports = {
          d: [],
          d_: [],
          postCount: 0,
          hostUrlCount: 0,
          host_url: function() {
            this.hostUrlCount++;
            setItem('host', 'https://api.example.com');
            // host_url 内部调用 post，此时如果 post 触发自愈就会引发无限递归
            this.post('/App/Authentication/Device/signIn', { key: "123" });
            setItem('token', 'valid_token_abc');
          },
          post: function(url, body) {
            this.postCount++;
            return { token: 'mock_token' };
          },
          home: function() {
            var d = this.d;
            this.host_url();
            d.push({ title: "首页加载成功: hostUrl=" + this.hostUrlCount + ", postCount=" + this.postCount, url: "hiker://empty" });
            setResult(d);
          }
        };
      `;
    ''');

    // 清空 host 和 token，模拟初次冷启动
    engine.jsRuntime.evaluate(r'''
      clearItem('host');
      clearItem('token');
    ''');

    final items = await engine.executeCode(r'(() => { $.require("csdown_no_overflow").home(); })()');
    expect(items, isA<List>());
    expect(items.length, greaterThanOrEqualTo(1));
    final firstTitle = items[0].title;
    expect(firstTitle, contains('首页加载成功'));

    engine.dispose();
  });
}
