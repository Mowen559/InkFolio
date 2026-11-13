import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('HikerIsolateRunner 独立子线程沙箱执行与防阻塞测试', () {
    test('1. 在独立 Isolate 中执行同步 JS 代码与求值', () async {
      final rule = HikerRule(
        id: 'isolate_test_1',
        title: 'IsolateRunnerTest',
        url: 'hiker://empty',
        findRule: '''
          js:
          var d = [];
          for (var i = 1; i <= 3; i++) {
            d.push({
              title: "Item " + i,
              url: "hiker://item/" + i,
              desc: "From Isolate Worker"
            });
          }
          setResult(d);
        ''',
      );

      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: 'hiker://empty',
        page: 1,
      );

      expect(items.length, equals(3));
      expect(items[0].title, equals('Item 1'));
      expect(items[0].desc, equals('From Isolate Worker'));
      expect(items[2].title, equals('Item 3'));
    });

    test('2. 在独立 Isolate 中遇到网络超时请求时，完全在后台子线程阻塞，主线程接收结果零异常', () async {
      final rule = HikerRule(
        id: 'isolate_test_2',
        title: 'IsolateTimeoutTest',
        url: 'hiker://empty',
        findRule: '''
          js:
          var d = [];
          // 请求不可达测试保留 IP (RFC 5737)，模拟超时
          var res = request("http://192.0.2.1:54321/timeout", {timeout: 1000});
          d.push({
            title: "TimeoutFinished",
            desc: String(res)
          });
          setResult(d);
        ''',
      );

      final stopwatch = Stopwatch()..start();
      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: 'hiker://empty',
        page: 1,
      );
      final duration = stopwatch.elapsedMilliseconds;

      expect(items.length, equals(1));
      expect(items[0].title, equals('TimeoutFinished'));
      expect(items[0].desc, equals(''));
      // ignore: avoid_print
      print('Isolate 执行耗时: ${duration}ms (全在后台子线程完成，主线程完全异步等待)');
    });
  });
}
