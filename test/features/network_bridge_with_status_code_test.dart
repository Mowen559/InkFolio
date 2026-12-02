import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('EngineNetworkBridge & BatchExecute 探活与防死锁专项测试', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hiker_net_test_');
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    HikerRule createTestRule(String title) {
      return HikerRule(
        id: 'test_${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        author: 'AI',
        version: '1.0',
        url: 'https://example.com',
        findRule: 'js:[]',
      );
    }

    test('1. fetch(url, {withStatusCode: true}) 经由 httpFetchHandler 成功返回状态码信封且不崩溃', () async {
      Map<String, dynamic>? capturedSpec;

      final engine = HikerJsEngine(
        rule: createTestRule('探活信封测试'),
        ruleFilesDirectory: tempDir.path,
        httpFetchHandler: (spec) {
          capturedSpec = Map<String, dynamic>.from(spec);
          final withStatusCode = spec['withStatusCode'] == true;
          final rawUrl = spec['url']?.toString() ?? spec['rawUrl']?.toString() ?? '';

          if (withStatusCode) {
            return jsonEncode({
              'statusCode': 200,
              'code': 200,
              'headers': {'content-type': 'text/html; charset=utf-8'},
              'body': '<html><body>Wogg Domain Probe Success</body></html>',
              'url': rawUrl,
            });
          }
          return '<html><body>Wogg Domain Probe Success</body></html>';
        },
      );

      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var probeUrl = 'https://www.wogg.net/index.php';
          var resp = fetch(probeUrl, {
            withStatusCode: true,
            timeout: 3000
          });
          var code = JSON.parse(resp).statusCode;
          setResult([{
            title: 'PROBE_STATUS:' + code,
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('PROBE_STATUS:200'));
        expect(capturedSpec, isNotNull);
        expect(capturedSpec!['withStatusCode'], isTrue);
        expect(capturedSpec!['url'], equals('https://www.wogg.net/index.php'));
      } finally {
        engine.dispose();
      }
    });

    test('2. batchExecute 在单任务内部异常或网络超时失败时不阻断队列平滑推进', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('批处理容错测试'),
        ruleFilesDirectory: tempDir.path,
      );

      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var executed = [];
          var tasks = [
            {
              id: 'wogg',
              func: function() {
                // 模拟首个源探活抛出网络异常
                throw new Error('Connect timeout: wogg.net');
              }
            },
            {
              id: 'mogg',
              func: function() {
                return [{ title: '木偶哥哥结果', url: 'hiker://empty' }];
              }
            },
            {
              id: 'yydsys',
              func: function() {
                return [{ title: '多多影视结果', url: 'hiker://empty' }];
              }
            }
          ];

          var progressSteps = [];
          batchExecute(tasks, {
            param: { i: 0, all: 3 },
            func: function(param, id, error, result) {
              progressSteps.push(id + '@' + param.i + (error ? ':ERR' : ':OK'));
            }
          });

          setResult([{
            title: progressSteps.join('|'),
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('wogg@1:ERR|mogg@2:OK|yydsys@3:OK'));
      } finally {
        engine.dispose();
      }
    });

    test('3. batchExecute 支持规则作者在回调内自行递增 param.i', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('规则自增计数测试'),
        ruleFilesDirectory: tempDir.path,
      );

      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var tasks = [
            { func: function() { return 1; } },
            { func: function() { return 2; } },
            { func: function() { return 3; } }
          ];

          var recordedSteps = [];
          batchExecute(tasks, {
            param: { i: 0, all: 3 },
            func: function(param, id, err, res) {
              // 模拟《云盘君.简》官方规则模式：规则自己写 param.i += 1
              param.i += 1;
              recordedSteps.push(param.i + '/' + param.all);
            }
          });

          setResult([{
            title: recordedSteps.join('|'),
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('2/3|3/3|4/3'));
      } finally {
        engine.dispose();
      }
    });

    test('4. HikerHttpExecutor 与 HikerNetworkBridge 统一断路器熔断验证', () async {
      final host = 'dead-domain-${DateTime.now().millisecondsSinceEpoch}.xyz';
      final testUrl = 'http://$host/probe';

      expect(HikerNetworkBridge.isHostBlocked(host), isFalse);

      // 手动触发熔断或经由失败记录
      HikerNetworkBridge.recordHostFailure(host, 15000);
      expect(HikerNetworkBridge.isHostBlocked(host), isTrue);

      final sw = Stopwatch()..start();
      final res = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: testUrl,
        withStatusCode: true,
      );
      final elapsed = sw.elapsedMilliseconds;

      // 处于熔断期的请求应秒级（< 50ms）拦截放行，绝不产生网络 I/O
      expect(elapsed, lessThan(50));
      expect(res, contains('"statusCode":500'));

      // 重置熔断
      HikerNetworkBridge.resetHostFailure(host);
      expect(HikerNetworkBridge.isHostBlocked(host), isFalse);
    });

    test('5. batchExecute 嵌套探活时间墙预算守卫有效截断', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('嵌套时间预算测试'),
        ruleFilesDirectory: tempDir.path,
      );

      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var outerLog = [];
          batchExecute([
            {
              id: 'outer_task_1',
              func: function() {
                var innerSteps = 0;
                // 模拟规则在单个源内执行深度嵌套探活（50 个耗时子任务）
                var probeTasks = [];
                for (var k = 0; k < 50; k++) {
                  probeTasks.push({
                    func: function() {
                      // 模拟任务微延迟
                      var end = Date.now() + 100;
                      while(Date.now() < end) {}
                      innerSteps++;
                      return null;
                    }
                  });
                }
                batchExecute(probeTasks, {
                  func: function() {}
                });
                return 'inner_finished_count:' + innerSteps;
              }
            }
          ], {
            func: function(p, id, err, res) {
              outerLog.push(res);
            }
          });

          setResult([{
            title: outerLog.join(';'),
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.length, equals(1));
        // 50 个 100ms 任务理论耗时 5000ms，但在 3500ms 时间墙守卫下被安全截断，完成次数必然少于 45
        final countStr = items.first.title.replaceAll('inner_finished_count:', '');
        final count = int.tryParse(countStr) ?? 0;
        expect(count, greaterThan(0));
        expect(count, lessThan(45), reason: '嵌套批处理在超过 3500ms 时必须安全截断，防止死等全部任务');
      } finally {
        engine.dispose();
      }
    });

    test('6. QuickJS 真实加载 hiker-core-shim.bundle.js 与 __hostBridge，验证 method_* / CALLBACK_KEY 与文件级 fetchCache', () async {
      var fetchCalls = 0;
      final engine = HikerJsEngine(
        rule: createTestRule('统一垫片QuickJS验真'),
        ruleFilesDirectory: tempDir.path,
        httpFetchHandler: (spec) {
          fetchCalls++;
          return '{"dict":"ok_$fetchCalls"}';
        },
      );

      try {
        final cacheUrl = 'https://cache.test/dict_${DateTime.now().microsecondsSinceEpoch}.json';
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode('''
          method_setLastChapterRule.invoke(javaContext, 'js:1');
          var XmlBuilder = findJavaClass('com.example.hikerview.service.parser.XmlToJson\$Builder');
          var xmlData = XmlBuilder.source('<rss><channel><title>X</title></channel></rss>').build().toJson();
          var jUrl = joinUrl('https://a.test/p/1.html', '/v/2.m3u8');
          var d1 = fetchCache('$cacheUrl', 24);
          var d2 = fetchCache('$cacheUrl', 24);
          method_setResult.invoke(javaContext, [{
            title: d1 + '|' + d2 + '|xml:' + xmlData.rss.channel.title + '|u:' + jUrl + '|cb:' + CALLBACK_KEY + '|type:' + MY_TYPE,
            url: 'hiker://empty'
          }], CALLBACK_KEY, MY_RULE, MY_TYPE);
        ''');

        expect(fetchCalls, equals(1));
        expect(items.length, equals(1));
        expect(items.first.title, contains('{"dict":"ok_1"}|{"dict":"ok_1"}|xml:X|u:https://a.test/v/2.m3u8|cb:|type:'));
        final libsDir = Directory('${tempDir.path}/libs');
        expect(libsDir.existsSync(), isTrue);
        expect(
          libsDir.listSync().where((e) => e.path.endsWith('.js')).isNotEmpty,
          isTrue,
        );
        expect(
          libsDir.listSync().where((e) => e.path.endsWith('.meta.json')).isNotEmpty,
          isTrue,
        );
      } finally {
        engine.dispose();
      }
    });
  });
}
