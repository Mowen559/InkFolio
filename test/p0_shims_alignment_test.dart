import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('P0 核心能力与跨端对齐严苛验证 (P0 Shims Alignment Suite)', () {
    late HikerRule dummyRule;

    setUp(() {
      dummyRule = HikerRule(
        id: '9999',
        title: 'P0对齐测试规则',
        url: 'hiker://empty',
        findRule: '',
      );
    });

    test('1. javax.crypto.Cipher 真实 AES 加解密闭环验证', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var plainText = 'DeepCloud-Hiker-P0-Verify';
          var keyHex = '0123456789abcdef0123456789abcdef'; // 16 bytes hex (128-bit)
          var keyBytes = [];
          for (var i = 0; i < keyHex.length; i += 2) {
            keyBytes.push(parseInt(keyHex.substr(i, 2), 16));
          }

          var keySpec = new SecretKeySpec(keyBytes, 'AES');
          var cipher = Cipher.getInstance('AES/ECB/PKCS5Padding');
          cipher.init(Cipher.ENCRYPT_MODE, keySpec);
          var encryptedBytes = cipher.doFinal(plainText);

          var decipher = Cipher.getInstance('AES/ECB/PKCS5Padding');
          decipher.init(Cipher.DECRYPT_MODE, keySpec);
          var decryptedBytes = decipher.doFinal(encryptedBytes);

          var decryptedStr = '';
          for (var j = 0; j < decryptedBytes.length; j++) {
            decryptedStr += String.fromCharCode(decryptedBytes[j]);
          }

          return JSON.stringify({
            plainText: plainText,
            decryptedStr: decryptedStr,
            isMatch: decryptedStr === plainText,
            hasJavaxCipher: typeof javax.crypto.Cipher !== 'undefined'
          });
        })()
      ''');

      if (ret.isError) {
        // ignore: avoid_print
        print('TEST 1 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      final jsonMap = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(jsonMap['hasJavaxCipher'], isTrue);
      expect(jsonMap['isMatch'], isTrue);
      expect(jsonMap['decryptedStr'], equals('DeepCloud-Hiker-P0-Verify'));

      engine.dispose();
    });

    test('2. BigInteger 真实大数算术与位运算验证', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var a = new BigInteger('12345678901234567890');
          var b = new BigInteger('98765432109876543210');
          var sum = a.add(b).toString();
          var diff = b.subtract(a).toString();
          var modVal = a.mod(new BigInteger('1000')).toString();
          var shiftVal = (new BigInteger('1')).shiftLeft(10).toString(); // 1024
          var BI = Packages.java.math.BigInteger;
          var p = new BI('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', 16);
          var gx = new BI('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296', 16);
          var invOk = gx.multiply(gx.modInverse(p)).mod(p).equals(BI.ONE);
          var bitOk = p.bitLength() === 256 && p.testBit(0) === true && p.signum() === 1;

          return JSON.stringify({
            sum: sum,
            diff: diff,
            modVal: modVal,
            shiftVal: shiftVal,
            invOk: invOk,
            bitOk: bitOk
          });
        })()
      ''');

      if (ret.isError) {
        // ignore: avoid_print
        print('TEST 2 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      final jsonMap = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(jsonMap['sum'], equals('111111111011111111100'));
      expect(jsonMap['diff'], equals('86419753208641975320'));
      expect(jsonMap['modVal'], equals('890'));
      expect(jsonMap['shiftVal'], equals('1024'));
      expect(jsonMap['invOk'], isTrue);
      expect(jsonMap['bitOk'], isTrue);

      engine.dispose();
    });

    test('3. XPath 解析器轻量植入 (xpath, xpa, xpathArray) 验证', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      const testXml = '''<?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>DeepCloud Feed</title>
            <item>
              <title>Episode 1</title>
              <link>https://example.com/ep1</link>
            </item>
            <item>
              <title>Episode 2</title>
              <link>https://example.com/ep2</link>
            </item>
            <item>
              <title>Episode 3</title>
              <link>https://example.com/ep3</link>
            </item>
          </channel>
        </rss>
      ''';

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var xml = ${jsonEncode(testXml)};
          var firstTitle = xpath(xml, '//channel/title/text()');
          var items = xpa(xml, '//item/title/text()');

          return JSON.stringify({
            firstTitle: firstTitle,
            items: items,
            itemCount: items ? items.length : 0
          });
        })()
      ''');

      if (ret.isError) {
        // ignore: avoid_print
        print('TEST 3 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      final jsonMap = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(jsonMap['firstTitle'], equals('DeepCloud Feed'));
      expect(jsonMap['itemCount'], equals(3));
      expect(jsonMap['items'], equals(['Episode 1', 'Episode 2', 'Episode 3']));

      engine.dispose();
    });

    test('4. SimpleDateFormat 真实格式化与解析验证', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var sdf = new SimpleDateFormat('yyyy-MM-dd HH:mm:ss');
          var date = new Date(1700000000000);
          var formatted = sdf.format(date);
          var parsedDate = sdf.parse('2026-11-12 08:30:00');
          var parsedYear = parsedDate ? parsedDate.getFullYear() : 0;
          var parsedMonth = parsedDate ? (parsedDate.getMonth() + 1) : 0;
          var parsedDay = parsedDate ? parsedDate.getDate() : 0;

          return JSON.stringify({
            hasFormat: typeof formatted === 'string' && formatted.length > 0,
            parsedYear: parsedYear,
            parsedMonth: parsedMonth,
            parsedDay: parsedDay
          });
        })()
      ''');

      if (ret.isError) {
        // ignore: avoid_print
        print('TEST 4 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      final jsonMap = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(jsonMap['hasFormat'], isTrue);
      expect(jsonMap['parsedYear'], equals(2026));
      expect(jsonMap['parsedMonth'], equals(11));
      expect(jsonMap['parsedDay'], equals(12));

      engine.dispose();
    });

    test('5. preRule 自动化生命周期闭环与全局作用域逃逸验证', () async {
      final ruleWithPreRule = HikerRule(
        id: '8888',
        title: 'PreRule测试规则',
        url: 'hiker://empty',
        preRule: '''
          var GLOBAL_TEST_FLAG = 'P0_PRE_RULE_ACTIVE';
          function getCustomPrefix() {
            return 'PREFIX:';
          }
        ''',
        findRule: '''
          js:
          var title = getCustomPrefix() + GLOBAL_TEST_FLAG;
          setResult([
            {
              title: title,
              col_type: 'text_1'
            }
          ]);
        ''',
      );

      final engine = HikerJsEngine(rule: ruleWithPreRule);
      await engine.initSandbox(currentUrl: ruleWithPreRule.url);

      final items = await engine.executeHome();
      expect(items, isNotEmpty);
      expect(items.first.title, equals('PREFIX:P0_PRE_RULE_ACTIVE'));

      engine.dispose();
    });

    test('6. 顶层全局对象直接引用安全性验证', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      // 在脚本中不加 window. 或 global.，直接裸写名称
      final ret = jsRuntime.evaluate('''
        (function() {
          var checks = {
            hasCipher: typeof Cipher !== 'undefined',
            hasSecretKeySpec: typeof SecretKeySpec !== 'undefined',
            hasIvParameterSpec: typeof IvParameterSpec !== 'undefined',
            hasBigInteger: typeof BigInteger !== 'undefined',
            hasSimpleDateFormat: typeof SimpleDateFormat !== 'undefined',
            hasXpath: typeof xpath !== 'undefined',
            hasXpa: typeof xpa !== 'undefined',
            hasJavax: typeof javax !== 'undefined',
            hasAndroid: typeof android !== 'undefined'
          };
          return JSON.stringify(checks);
        })()
      ''');

      if (ret.isError) {
        // ignore: avoid_print
        print('TEST 6 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      final jsonMap = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(jsonMap['hasCipher'], isTrue);
      expect(jsonMap['hasSecretKeySpec'], isTrue);
      expect(jsonMap['hasIvParameterSpec'], isTrue);
      expect(jsonMap['hasBigInteger'], isTrue);
      expect(jsonMap['hasSimpleDateFormat'], isTrue);
      expect(jsonMap['hasXpath'], isTrue);
      expect(jsonMap['hasXpa'], isTrue);
      expect(jsonMap['hasJavax'], isTrue);
      expect(jsonMap['hasAndroid'], isTrue);

      engine.dispose();
    });
  });
}
