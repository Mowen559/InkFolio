import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HikerRule testRule;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('hiker_parity_test_');
    testRule = HikerRule(
      id: 'test_parity_rule',
      title: '能力补齐全量对齐测试',
      author: 'Test',
      version: '1',
      url: 'https://test.com',
    );
  });

  tearDownAll(() async {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('海阔视界原版能力全量补齐测试 (Missing Capabilities Parity)', () {
    test('1. Rhino / Java 垫片防崩测试 (importClass, importPackage, JavaImporter, Packages, Thread)', () async {
      final engine = HikerJsEngine(rule: testRule);
      await engine.initSandbox(currentUrl: testRule.url);

      final jsResult = engine.jsRuntime.evaluate('''
        (function() {
          importClass();
          importPackage();
          var imp = JavaImporter();
          var p = Packages.java;
          var t = Thread.currentThread().getName();
          return (typeof imp === 'object') && (typeof p === 'object') && (t === 'main');
        })()
      ''');

      expect(jsResult.stringResult, equals('true'));
      engine.dispose();
    });

    test('2. 异步网络与本地 TTL 缓存测试 (fetchAsync, requestAsync, fetchCache, getPrivateJS)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        httpFetchHandler: (spec) => 'mock_network_content',
      );
      await engine.initSandbox(currentUrl: testRule.url);

      // 测试 fetchAsync / requestAsync
      final asyncRes = engine.jsRuntime.evaluate('''
        (function() {
          var capturedKey = '';
          var capturedData = '';
          fetchAsync('https://api.example.com/data', {}, 'myKey', function(k, d) {
            capturedKey = k;
            capturedData = d;
          });
          return capturedKey + '::' + capturedData;
        })()
      ''');
      expect(asyncRes.stringResult, equals('myKey::mock_network_content'));

      // 测试 fetchCache
      final cacheRes = engine.jsRuntime.evaluate('''
        (function() {
          var first = fetchCache('https://api.example.com/cached', 1);
          var second = fetchCache('https://api.example.com/cached', 1);
          return (first === second && first === 'mock_network_content') ? 'true' : 'false';
        })()
      ''');
      expect(cacheRes.stringResult, equals('true'));

      // 测试 getPrivateJS
      engine.jsRuntime.evaluate('putMyVar("__private_js_testKey", "my_secret_code");');
      final privateJs = engine.jsRuntime.evaluate('getPrivateJS("testKey");');
      expect(privateJs.stringResult, equals('my_secret_code'));

      engine.dispose();
    });

    test('3. 批量网络抓取并发通道测试 (batchFetch / bf)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        httpFetchHandler: (spec) => 'res_${spec['rawUrl']}',
      );
      await engine.initSandbox(currentUrl: testRule.url);

      final batchRes = engine.jsRuntime.evaluate('''
        (function() {
          var tasks = [
            'https://a.com',
            { url: 'https://b.com' }
          ];
          var list = batchFetch(tasks);
          return JSON.stringify(list);
        })()
      ''');

      expect(batchRes.stringResult, equals(jsonEncode(['res_https://a.com', 'res_https://b.com'])));
      engine.dispose();
    });

    test('4. M3U8 净化与代理缓存测试 (fixM3u8, cacheM3u8, batchCacheM3u8)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        httpFetchHandler: (spec) => '#EXTM3U\n#EXTINF:10,\nhttp://ts.com/1.ts\n#EXT-X-ENDLIST',
        cacheM3u8Handler: (url, content) => 'http://127.0.0.1:local_proxy/mock.m3u8',
      );
      await engine.initSandbox(currentUrl: testRule.url);

      final m3u8Res = engine.jsRuntime.evaluate('''
        (function() {
          var fixed = fixM3u8('http://v.com/a.m3u8', '#EXTM3U\\nhttp://ad.ts\\nhttp://real.ts', { adRegexes: ['ad\\\\.ts'] });
          var cached = cacheM3u8('http://v.com/a.m3u8');
          var batch = batchCacheM3u8(['http://v.com/1.m3u8', 'http://v.com/2.m3u8']);
          return JSON.stringify({
            fixedContainsAd: fixed.indexOf('ad.ts') !== -1,
            cached: cached,
            batchLen: batch.length
          });
        })()
      ''');

      final map = jsonDecode(m3u8Res.stringResult);
      expect(map['fixedContainsAd'], isFalse);
      expect(map['cached'], equals('http://127.0.0.1:local_proxy/mock.m3u8'));
      expect(map['batchLen'], equals(2));
      engine.dispose();
    });

    test('5. 生命周期监听与派发闭环测试 (addListener, dispatchLifecycleEvent)', () async {
      final engine = HikerJsEngine(rule: testRule);
      await engine.initSandbox(currentUrl: testRule.url);

      engine.jsRuntime.evaluate('''
        var __onCloseCalled = false;
        addListener('onClose', function() {
          __onCloseCalled = true;
        });
      ''');

      // 宿主调用 dispatchLifecycleEvent
      engine.dispatchLifecycleEvent('onClose');

      final isCalled = engine.jsRuntime.evaluate('String(__onCloseCalled)');
      expect(isCalled.stringResult, equals('true'));
      engine.dispose();
    });

    test('6. 规则元数据、云剪贴板与聚阅一级脱机自愈测试 (getColTypes, sharePaste, yiji)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        sharePasteHandler: (c, p) => 'paste_id_12345',
        rulesMetaHandler: (op, count) => op == 'colTypes' ? ['text_1', 'movie_3'] : 42,
      );
      await engine.initSandbox(currentUrl: testRule.url);

      final res = engine.jsRuntime.evaluate('''
        (function() {
          var paste = sharePaste('my_rule_code');
          var yijiList = yiji();
          return JSON.stringify({
            paste: paste,
            yijiTitle: yijiList[0].title,
            yijiUrl: yijiList[0].url
          });
        })()
      ''');

      final map = jsonDecode(res.stringResult);
      expect(map['paste'], equals('paste_id_12345'));
      expect(map['yijiTitle'], contains('聚阅√'));
      expect(map['yijiUrl'], equals('hiker://empty'));
      engine.dispose();
    });

    test('7. 本地文件 Hex 二进制与拷贝测试 (writeFileHex, writeHexFile, copyFiles)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        ruleFilesDirectory: tempDir.path,
      );
      await engine.initSandbox(currentUrl: testRule.url);

      final fileTestRes = engine.jsRuntime.evaluate('''
        (function() {
          // 48656c6c6f = 'Hello'
          var writeOk = writeFileHex('test.bin', '48656c6c6f');
          var copyOk = copyFiles('test.bin', 'test_copy.bin');
          var readContent = readFile('test_copy.bin');
          return (writeOk && copyOk && (readContent === 'Hello')) ? 'true' : 'false';
        })()
      ''');

      expect(fileTestRes.stringResult, equals('true'));
      engine.dispose();
    });

    test('8. 原生加解密哈希与别名测试 (md5, sha1, sha256, base64Encode, base64Decode, \$.md5, \$.sha1, \$.sha256)', () async {
      final engine = HikerJsEngine(rule: testRule);
      await engine.initSandbox(currentUrl: testRule.url);

      final cryptoRes = engine.jsRuntime.evaluate('''
        (function() {
          var m = md5('hello world');
          var s1 = sha1('hello world');
          var s256 = sha256('hello world');
          var b64e = base64Encode('hello world');
          var b64d = base64Decode(b64e);
          var dollarMd5 = \$.md5('hello world');
          var dollarSha1 = \$.sha1('hello world');
          var dollarSha256 = \$.sha256('hello world');

          return JSON.stringify({
            md5Match: m === '5eb63bbbe01eeed093cb22bb8f5acdc3',
            sha1Match: s1 === '2aae6c35c94fcfb415dbe95f408b9ce91ee846ed',
            sha256Match: s256 === 'b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9',
            b64Match: b64d === 'hello world',
            dollarMatch: (dollarMd5 === m) && (dollarSha1 === s1) && (dollarSha256 === s256)
          });
        })()
      ''');

      final map = jsonDecode(cryptoRes.stringResult);
      expect(map['md5Match'], isTrue);
      expect(map['sha1Match'], isTrue);
      expect(map['sha256Match'], isTrue);
      expect(map['b64Match'], isTrue);
      expect(map['dollarMatch'], isTrue);
      engine.dispose();
    });

    test('9. 剪贴板交互闭环测试 (copy, setClipboard, getClipboard)', () async {
      final engine = HikerJsEngine(rule: testRule);
      await engine.initSandbox(currentUrl: testRule.url);

      final clipRes = engine.jsRuntime.evaluate('''
        (function() {
          copy('clipboard_test_data');
          var got = getClipboard();
          setClipboard('clipboard_data_2');
          var got2 = getClipboard();
          return JSON.stringify({
            got: got,
            got2: got2
          });
        })()
      ''');

      final map = jsonDecode(clipRes.stringResult);
      expect(map['got'], equals('clipboard_test_data'));
      expect(map['got2'], equals('clipboard_data_2'));
      engine.dispose();
    });

    test('10. 动态页面控制、环境变量与原生上下文扩展测试 (showLoading, setPageTitle, getResCode, getUrl, getRule, getUaObject, getIP, isLogin, putVar2, evalScript, error)', () async {
      String changedTitle = '';
      String changedPic = '';
      final engine = HikerJsEngine(
        rule: testRule,
        onPageTitleChanged: (t) => changedTitle = t,
        onPagePicUrlChanged: (p) => changedPic = p,
      );
      await engine.initSandbox(currentUrl: 'https://test.com/video?id=123');

      final envRes = engine.jsRuntime.evaluate('''
        (function() {
          showLoading('加载中...');
          hideLoading();
          setPageTitle('新标题');
          setPagePic('https://img.com/cover.jpg');

          var code = getResCode();
          var aliasCode = getCode();
          var u = getUrl();
          var r = JSON.parse(getRule());
          var uaObj = JSON.parse(getUaObject());
          var ip = getIP();
          var login = isLogin();

          putVar2('test_num_var', { a: 1, b: 'two' });
          var readObj = JSON.parse(getMyVar('test_num_var'));

          var evalVal = evalScript('1 + 2 + 3');

          error('测试异常中断');
          var errList = getResult();

          return JSON.stringify({
            codeEquals: code === aliasCode,
            urlMatch: u === 'https://test.com/video?id=123',
            ruleTitle: r.title,
            hasUa: typeof uaObj.mobileUa === 'string' && typeof uaObj.pcUa === 'string',
            ip: ip,
            login: login,
            readObjMatch: readObj.a === 1 && readObj.b === 'two',
            evalVal: evalVal,
            hasErr: errList.length === 1 && errList[0].extra && errList[0].extra.isError === true
          });
        })()
      ''');

      final map = jsonDecode(envRes.stringResult);
      expect(map['codeEquals'], isTrue);
      expect(map['urlMatch'], isTrue);
      expect(map['ruleTitle'], equals(testRule.title));
      expect(map['hasUa'], isTrue);
      expect(map['ip'], equals('127.0.0.1'));
      expect(map['login'], isTrue);
      expect(map['readObjMatch'], isTrue);
      expect(map['evalVal'], equals(6));
      expect(map['hasErr'], isTrue);
      expect(changedTitle, equals('新标题'));
      expect(changedPic, equals('https://img.com/cover.jpg'));
      engine.dispose();
    });

    test('11. 沙箱文件系统路径转换与下载契约测试 (getPath, downloadFile, requireDownload)', () async {
      final engine = HikerJsEngine(
        rule: testRule,
        ruleFilesDirectory: tempDir.path,
        httpFetchHandler: (spec) => 'mock_downloaded_data',
      );
      await engine.initSandbox(currentUrl: testRule.url);

      final pathRes = engine.jsRuntime.evaluate('''
        (function() {
          var p = getPath('hiker://files/sub/file.txt');
          var dlPath = downloadFile('https://dl.com/file.bin', 'test_dl.bin');
          var dlContent = readFile('test_dl.bin');
          var reqPath = requireDownload('https://dl.com/file.bin', 'test_dl.bin');
          return JSON.stringify({
            hasFileProtocol: p.indexOf('file:') === 0,
            hasSubPath: p.indexOf('file.txt') !== -1,
            dlContent: dlContent,
            reqPath: reqPath
          });
        })()
      ''');

      final map = jsonDecode(pathRes.stringResult);
      expect(map['hasFileProtocol'], isTrue);
      expect(map['hasSubPath'], isTrue);
      expect(map['dlContent'], equals('mock_downloaded_data'));
      expect(map['reqPath'], equals('test_dl.bin'));
      engine.dispose();
    });
  });
}
