import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('全量规则防卡死与防崩溃自动化压力测试矩阵 (Rule Engine Stress Matrix)', () {
    test('1. [防卡死] 网络死链毫秒级快熔断测试 (杜绝 Process.runSync 阻塞 UI 8~15 秒)', () async {
      final rule = HikerRule(
        id: 'test_timeout',
        title: '超时熔断测试',
        url: 'hiker://empty',
        findRule: '',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final stopwatch = Stopwatch()..start();
      // 请求一个不可达的保留私有黑洞 IP
      final ret = engine.jsRuntime.evaluate('''
        (function() {
          var res = fetch('http://10.255.255.1:54321/blackhole_test', { timeout: 1000 });
          return String(res || '');
        })()
      ''');
      stopwatch.stop();

      print('[测试 1 耗时]: ${stopwatch.elapsedMilliseconds}ms, 返回长度: ${ret.stringResult.length}');
      // 必须在 3.5 秒内强行熔断退出，绝不允许原代码的 8~15 秒阻塞卡死
      expect(stopwatch.elapsedMilliseconds, lessThan(3500), reason: '网络超时未能在 3.5 秒内熔断，存在卡死 UI 风险！');
      expect(ret.stringResult, equals(''));
    });

    test('2. [防闪退] 模块循环依赖与深度看门狗防御测试 (阻断 CommonJS 循环递归打爆 C 栈 0xC00000FD)', () async {
      final rule = HikerRule(
        id: 'test_circular',
        title: '循环依赖防御测试',
        url: 'hiker://empty',
        findRule: '',
        pages: jsonEncode([
          {'name': 'modA', 'rule': "js:\$.require('modB'); return 'A_DONE';"},
          {'name': 'modB', 'rule': "js:\$.require('modA'); return 'B_DONE';"},
          {'name': 'selfRecurse', 'rule': "js:\$.require('selfRecurse'); return 'SELF_DONE';"},
        ]),
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 验证循环引用 A -> B -> A 绝不会造成无限递归爆栈
      final retA = engine.jsRuntime.evaluate('''
        (function() {
          var a = \$.require('modA');
          var self = \$.require('selfRecurse');
          return 'SAFE_PASS';
        })()
      ''');

      print('[测试 2 循环依赖防御结果]: ${retA.stringResult}');
      expect(retA.isError, isFalse);
      expect(retA.stringResult, equals('SAFE_PASS'));
    });

    test('3. [防闪退] BigInt 与 CryptoJS 核心垫片及 getCryptoJS 递归斩断验证', () async {
      final rule = HikerRule(
        id: 'test_shims',
        title: '加密垫片与递归斩断测试',
        url: 'hiker://empty',
        findRule: '',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final ret = engine.jsRuntime.evaluate('''
        (function() {
          var b = BigInt("1234567890123456");
          var cryptoReady = typeof CryptoJS !== 'undefined';
          var fnCode = getCryptoJS();
          eval(fnCode); // 验证第三方规则 eval(getCryptoJS()) 是否会陷入死循环
          var md5 = CryptoJS.MD5("test").toString();
          return JSON.stringify({
            bigint: typeof b !== 'undefined',
            cryptoReady: cryptoReady,
            evalPass: true,
            md5Match: md5 === "098f6bcd4621d373cade4e832627b4f6"
          });
        })()
      ''');

      print('[测试 3 加密垫片验证]: ${ret.stringResult}');
      expect(ret.isError, isFalse);
      final map = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(map['bigint'], isTrue);
      expect(map['cryptoReady'], isTrue);
      expect(map['evalPass'], isTrue);
      expect(map['md5Match'], isTrue);
    });

    test('4. [全量规则矩阵压测] 核心规则批次自动化健康体检', () async {
      final rulesJsonFile = File('../backend/engine-service/src/main/resources/hiker-rules/all_rules.json');
      expect(rulesJsonFile.existsSync(), isTrue, reason: 'all_rules.json 文件必须存在');
      final rulesList = (jsonDecode(rulesJsonFile.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();

      // 提取《云盘君.简》加上规则库中前 5 个典型规则进行体检
      final testCandidates = <Map<String, dynamic>>[];
      for (final r in rulesList) {
        if (r['title'] == '云盘君.简') {
          testCandidates.insert(0, r);
        } else if (testCandidates.length < 6 && r['find_rule'] != null && r['find_rule'].toString().isNotEmpty) {
          testCandidates.add(r);
        }
      }

      final report = <Map<String, dynamic>>[];

      for (final raw in testCandidates) {
        final title = raw['title']?.toString() ?? '未命名';
        final rule = HikerRule.fromJson(raw);
        final sw = Stopwatch()..start();
        final engine = HikerJsEngine(rule: rule);

        bool initSuccess = false;
        String? initErr;
        try {
          await engine.initSandbox(currentUrl: rule.url, page: 1);
          initSuccess = true;
        } catch (e) {
          initErr = e.toString();
        }

        // 模拟执行 preRule
        bool preRuleSuccess = false;
        String? preRuleErr;
        if (initSuccess && rule.preRule != null && rule.preRule!.isNotEmpty) {
          try {
            await engine.executePreRule();
            preRuleSuccess = true;
          } catch (e) {
            preRuleErr = e.toString();
          }
        } else {
          preRuleSuccess = true;
        }

        sw.stop();
        report.add({
          'title': title,
          'durationMs': sw.elapsedMilliseconds,
          'initSuccess': initSuccess,
          'initErr': initErr,
          'preRuleSuccess': preRuleSuccess,
          'preRuleErr': preRuleErr,
        });
      }

      print('\n================ [全量规则健康矩阵巡检报告] ================');
      for (final item in report) {
        print('规则: [${item['title']}] | 耗时: ${item['durationMs']}ms | 沙箱初始化: ${item['initSuccess'] ? '✅ 成功' : '❌ 失败: ' + (item['initErr'] ?? '')} | preRule: ${item['preRuleSuccess'] ? '✅ 成功' : '❌ 失败: ' + (item['preRuleErr'] ?? '')}');
        expect(item['initSuccess'], isTrue, reason: '规则 ${item['title']} 沙箱初始化失败');
        expect(item['preRuleSuccess'], isTrue, reason: '规则 ${item['title']} preRule 执行失败');
      }
      print('============================================================\n');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
