import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('HikerJsEngine 智能断路器与防卡死测试', () {
    test('同步网络请求在超时(exitCode 28)后快速熔断，第二次同域名请求秒级放行', () async {
      final rule = HikerRule(
        id: 'test_cb_1',
        title: 'CircuitBreakerTest',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 请求 RFC 5737 测试专用保留 IP (192.0.2.1)，模拟超时 (exitCode 28)
      final items1 = await engine.executeCode('''
        js:
        var d = [];
        var res = request("http://192.0.2.1:54321/timeout_test", {timeout: 1000});
        d.push({ title: "Res1", desc: res || "" });
        setResult(d);
      ''');
      expect(items1.first.desc, equals(''));

      // 验证断路器生效：同域名第二次请求应被断路器秒级放行，耗时应极短（< 150ms），绝对不阻塞主线程
      final stopwatch = Stopwatch()..start();
      final items2 = await engine.executeCode('''
        js:
        var d = [];
        var res = request("http://192.0.2.1:54321/timeout_test_2", {timeout: 1000});
        d.push({ title: "Res2", desc: res || "" });
        setResult(d);
      ''');
      final secondDuration = stopwatch.elapsedMilliseconds;

      expect(items2.first.desc, equals(''));
      expect(secondDuration, lessThan(150), reason: '断路器应秒级拦截已超时的 host，防止主线程冻结');

      engine.dispose();
    });
  });
}
