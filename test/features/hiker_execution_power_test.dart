import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔规则核心执行引擎强化测试', () {
    late HttpServer server;
    late String baseUrl;

    setUpAll(() async {
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/redirect') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set('Location', '$baseUrl/final');
          await req.response.close();
          return;
        }
        if (path == '/final') {
          req.response.statusCode = HttpStatus.ok;
          req.response.write('FINAL_TARGET');
          await req.response.close();
          return;
        }
        if (path == '/bin') {
          req.response.statusCode = HttpStatus.ok;
          req.response.add([0xDE, 0xAD, 0xBE, 0xEF]);
          await req.response.close();
          return;
        }
        if (path == '/echo') {
          final body = await utf8.decoder.bind(req).join();
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set('X-Echo-Method', req.method);
          req.response.write('${req.method}|${req.uri.query}|$body');
          await req.response.close();
          return;
        }
        if (path.startsWith('/slow/')) {
          final idx = path.substring('/slow/'.length);
          await Future<void>.delayed(const Duration(milliseconds: 120));
          req.response.statusCode = HttpStatus.ok;
          req.response.write('ITEM_$idx');
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    test('1. 纯 Dart HTTP 引擎: redirect:false 捕获 302 Location、toHex、onlyHeaders、PUT 方法', () async {
      // redirect: false 精准保留 302 与 Location
      final r302 = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/redirect',
        redirect: false,
        withHeaders: true,
      );
      final meta302 = jsonDecode(r302) as Map<String, dynamic>;
      expect(meta302['statusCode'], 302);
      expect((meta302['headers'] as Map)['location'], '$baseUrl/final');

      // redirect: true 自动跟踪到最终页
      final rFollow = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/redirect',
        redirect: true,
      );
      expect(rFollow, 'FINAL_TARGET');

      // toHex: true 精确输出原始二进制十六进制
      final rHex = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/bin',
        toHex: true,
      );
      expect(rHex, 'deadbeef');

      // onlyHeaders: true 仅取响应头
      final rHead = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/echo',
        onlyHeaders: true,
      );
      final metaHead = jsonDecode(rHead) as Map<String, dynamic>;
      expect(metaHead['statusCode'], 200);
      expect(metaHead['body'], '');
      expect((metaHead['headers'] as Map)['x-echo-method'], 'HEAD');

      // PUT + Map body 自动序列化
      final rPut = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: '$baseUrl/echo',
        method: 'PUT',
        body: {'k': 'v1', 'n': 2},
      );
      expect(rPut, 'PUT||k=v1&n=2');
    });

    test('2. batchFetch 真并发提速验证: 10 路 120ms 请求并发完成 < 700ms 且严格保序', () async {
      final tasks = List.generate(
        10,
        (i) => <String, dynamic>{'url': '$baseUrl/slow/$i'},
      );
      final watch = Stopwatch()..start();
      final results = await HikerHttpExecutor.instance.executeBatch(
        tasks,
        maxConcurrency: 10,
      );
      watch.stop();

      expect(results, List.generate(10, (i) => 'ITEM_$i'));
      // 串行 10*120ms >= 1200ms；真并发应显著快于 700ms
      expect(watch.elapsedMilliseconds, lessThan(700));
    });

    test('3. HikerIsolateRunner 端到端: JS 内调用 batchFetch/fetchWithHeaders/fetchOnlyHeaders/buildUrl/for each', () async {
      final rule = HikerRule(
        id: 'exec_power_test',
        title: '执行能力实测规则',
        url: 'hiker://empty',
      );
      final runner = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 15));
      addTearDown(runner.dispose);

      await runner.initSandbox(currentUrl: 'hiker://empty');
      final items = await runner.executeCode('''
        js:
        var u = buildUrl('$baseUrl/echo', { a: '1', b: 'hello' });
        var echoRes = fetch(u);
        var meta302 = JSON.parse(fetchWithHeaders('$baseUrl/redirect', { redirect: false }));
        var headMeta = JSON.parse(fetchOnlyHeaders('$baseUrl/echo'));
        var hexVal = fetch('$baseUrl/bin', { toHex: true });
        var batchRes = batchFetch(['$baseUrl/slow/0', '$baseUrl/slow/1', '$baseUrl/slow/2']);
        var joined = '';
        for each (var x in batchRes) {
          joined += x + ',';
        }
        setResult([{
          title: [echoRes, meta302.statusCode, meta302.headers.location, headMeta.headers['x-echo-method'], hexVal, joined].join(' | '),
          url: 'hiker://empty'
        }]);
      ''');

      expect(items, hasLength(1));
      final out = items.first.title;
      expect(out, contains('GET|a=1&b=hello|'));
      expect(out, contains('| 302 | $baseUrl/final |'));
      expect(out, contains('| HEAD | deadbeef |'));
      expect(out, contains('ITEM_0,ITEM_1,ITEM_2,'));
    });

    test('4. HikerHtmlParser 原生支持 Jsoup 高频伪类 (:contains/:containsOwn/:matches/:eq/:first/:last/:not)', () {
      const html = '''
      <html><body>
        <div class="tabs">
          <a class="tab ad">广告线路</a>
          <a class="tab">蓝光4K<span>52</span></a>
          <a class="tab">极速线路<span>12</span></a>
          <a class="tab">VIP线路-2026</a>
        </div>
      </body></html>
      ''';
      final parser = HikerHtmlParser();

      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:contains(蓝光)&&Text'), '蓝光4K52');
      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:containsOwn(极速)&&Text'), '极速线路12');
      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:matches(\\d{4})&&Text'), 'VIP线路-2026');
      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:eq(-1)&&Text'), 'VIP线路-2026');
      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:not(.ad):first&&Text'), '蓝光4K52');
      expect(HikerHtmlParser.pdfh(html, '.tabs&&a:last&&Text'), 'VIP线路-2026');

      final scriptHit = parser.parseScript(html, '.tabs&&a:contains(蓝光)&&Text', array: false);
      expect(scriptHit, '蓝光4K52');
    });

    test('5. HikerJsEngine Rhino for each 语法自愈直接运行验证', () async {
      final rule = HikerRule(id: 'rhino_test', title: 'Rhino语法测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, persistVariable: (_, __) async {});
      addTearDown(engine.dispose);
      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      final items = await engine.executeCode('''
        js:
        var arr = ['甲', '乙', '丙'];
        var sum = '';
        for each (var ch in arr) {
          sum += ch;
        }
        setResult([{ title: sum, url: 'hiker://empty' }]);
      ''');
      expect(items.first.title, '甲乙丙');
    });
  });
}
