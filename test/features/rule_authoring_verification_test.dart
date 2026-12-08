import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_content.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_runtime.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_verification.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_output.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';

void main() {
  Map<String, dynamic> rule() => {
        'title': '同名规则',
        'url': 'https://example.invalid/',
        'version': 1,
        'find_rule': 'js: setResult([]);'
      };
  final runtime = AuthoringRuntime.describe(hiker: true, deepApp: true);
  late AuthoringRunStore store;
  late RuleVerification verification;
  setUp(() {
    store = AuthoringRunStore();
    verification = RuleVerification(store);
  });
  Future<Map<String, dynamic>> run(Map<String, dynamic> args,
          {dynamic data = const [],
          Map<String, dynamic>? profile,
          Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
              execute}) =>
      verification.run(
          rule: rule(),
          args: args,
          runtime: profile ?? runtime,
          execute: execute ?? (_) async => {'success': true, 'items': data});
  test('A06 允许空列表可通过显式断言', () async {
    final r = await run({
      'assertions': {'minItems': 0}
    });
    expect(r['verification']['status'], 'passed');
    expect(r['executor']['mode'], 'fixture');
  });
  test('A07 运行通过而非空断言失败分层返回', () async {
    final r = await run({
      'assertions': {'minItems': 1}
    });
    expect(r['stages']['execution']['status'], 'passed');
    expect(r['stages']['assertions']['status'], 'failed');
    expect(r['verification']['status'], 'failed');
  });
  test('A08 缺少详情字段、错误URL与指定值可定位', () async {
    final r = await run({
      'assertions': {
        'requiredFields': ['title', 'episodes'],
        'allowedUrlSchemes': ['https'],
        'contains': {'field': 'title', 'value': 'expected'}
      }
    }, data: [
      {'title': 'x', 'url': 'ftp://example.invalid'}
    ]);
    final issues = r['cases'][0]['assertions']['diagnostics'] as List;
    expect(
        issues.map((d) => d['code']),
        containsAll(
            ['ASSERT_REQUIRED_FIELD', 'ASSERT_URL_SCHEME', 'ASSERT_CONTAINS']));
  });
  test('A09 两页身份重复失败，状态与入参隔离', () async {
    final seen = <int>[];
    final r = await run({
      'cases': [
        {
          'id': 'p1',
          'page': 1,
          'assertions': {'minItems': 1}
        },
        {
          'id': 'p2',
          'page': 2,
          'assertions': {'distinctFromCase': 'p1', 'identityField': 'id'}
        }
      ]
    }, execute: (a) async {
      seen.add(a['page']);
      a['rule']['title'] = '本次内部修改';
      return {
        'success': true,
        'items': [
          {'id': 1}
        ]
      };
    });
    expect(seen, [1, 2]);
    expect(r['verification']['status'], 'failed');
    expect(r['cases'][1]['assertions']['diagnostics'][0]['code'],
        'ASSERT_DUPLICATE_PAGE');
  });
  test('A01/A03 无引擎和不支持入口不产生执行调用', () async {
    var calls = 0;
    Future<Map<String, dynamic>> execute(Map<String, dynamic> a) async {
      calls++;
      return {'success': true};
    }

    final missing = await run({},
        profile: AuthoringRuntime.describe(hiker: false, deepApp: false),
        execute: execute);
    final lazy = await run({'entry': 'lazy'}, execute: execute);
    expect(calls, 0);
    expect(missing['cases'][0]['code'], 'ENGINE_UNAVAILABLE');
    expect(lazy['cases'][0]['code'], 'ENTRY_UNSUPPORTED');
  });
  test('A10 未声明断言不能认证整个规则', () async {
    final r = await run({}, data: [
      {'title': 'one'}
    ]);
    expect(r['success'], true);
    expect(r['verification']['status'], 'not_run');
    expect(r['verification']['uncovered'], contains('lazy'));
  });
  test('A05 执行异常独立报告', () async {
    final r =
        await run({}, execute: (_) async => throw StateError('actual failure'));
    expect(r['cases'][0]['code'], 'EXECUTION_FAILED');
    expect(r['success'], false);
  });
  test('A11 同标题并发日志按runId独立且不采集伪造raw logs', () async {
    Future<Map<String, dynamic>> execute(Map<String, dynamic> a) async {
      HikerDebugConsole.instance
          .record(ruleTitle: '同名规则', message: a['requestId']);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      return {
        'success': true,
        'items': [],
        'logs': ['global unwanted']
      };
    }

    final results = await Future.wait([
      run({'requestId': 'a'}, execute: execute),
      run({'requestId': 'b'}, execute: execute)
    ]);
    expect(results[0]['runId'], isNot(results[1]['runId']));
    expect((results[0]['logs'] as List).map((v) => v['message']), ['a']);
    expect((results[1]['logs'] as List).map((v) => v['message']), ['b']);
  });
  test('相同请求复用运行，同ID不同内容拒绝', () async {
    var calls = 0;
    Future<Map<String, dynamic>> execute(Map<String, dynamic> a) async {
      calls++;
      return {'success': true, 'items': []};
    }

    final a = await run({'requestId': 'dedupe'}, execute: execute),
        b = await run({'requestId': 'dedupe'}, execute: execute);
    expect(a['runId'], b['runId']);
    expect(calls, 1);
    await expectLater(
        run({'requestId': 'dedupe', 'entry': 'search'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'REQUEST_CONFLICT')));
  });
  test('A14 超时后的迟到日志不归入新结果，后例不冒充通过', () async {
    final pending = Completer<Map<String, dynamic>>();
    final r = await run({
      'totalTimeoutMs': 2000,
      'cases': [
        {'id': 'slow'},
        {'id': 'later'}
      ]
    }, execute: (_) async {
      await pending.future;
      HikerDebugConsole.instance.record(ruleTitle: '同名规则', message: 'late');
      return {'success': true, 'items': []};
    });
    expect(r['cases'][0]['code'], 'TIMEOUT');
    expect(r['cases'][1]['status'], 'not_run');
    pending.complete({});
    await Future<void>.delayed(Duration.zero);
    expect(store.query(r['runId'])['logs'], isEmpty);
  });
  test('A15 运行回执过期与容量限制', () async {
    var now = DateTime(2026, 12, 8);
    final local = AuthoringRunStore(clock: () => now, capacity: 1);
    final a = local.begin('x', 'signature', 'hash').run;
    expect(() => local.begin('y', 'sig', 'hash'),
        throwsA(isA<AuthoringFailure>()));
    a.finish({'success': true});
    now = now.add(const Duration(minutes: 16));
    expect(local.query(a.runId)['state'], 'expired');
    expect(() => local.begin('x', 'signature', 'hash'),
        throwsA(isA<AuthoringFailure>()));
  });
  test('A26 凭据脱敏、输出限额和分页', () async {
    final r = await run({}, execute: (_) async {
      HikerDebugConsole.instance.record(
          ruleTitle: '同名规则', message: 'Authorization: Bearer secret-token');
      return {
        'success': true,
        'items':
            List.generate(600, (i) => {'title': 'x' * 1000, 'cookie': 'a=b'})
      };
    });
    expect(r.toString(), isNot(contains('secret-token')));
    expect(r.toString(), isNot(contains('a=b')));
    expect(
        AuthoringOutput.bounded({
          'logs': ['Cookie: a=b']
        }).toString(),
        isNot(contains('a=b')));
    expect(r['truncated'] == true || r['truncatedOrRedacted'] == true, true);
  });
  test('拒绝超量用例和无效预算', () async {
    await expectLater(
        run({
          'cases': List.generate(9, (i) => {'id': '$i'})
        }),
        throwsA(isA<AuthoringFailure>()));
    await expectLater(
        run({'totalTimeoutMs': 121000}), throwsA(isA<AuthoringFailure>()));
  });
  test('批量用例深复制 state/params，执行器修改不会污染下个用例或原入参', () async {
    final args = {
      'state': {
        'nested': {'value': 0}
      },
      'params': {
        'values': [1]
      },
      'cases': [
        {'id': 'first'},
        {'id': 'second'}
      ]
    };
    final seen = <int>[];
    await run(args, execute: (a) async {
      seen.add(a['state']['nested']['value']);
      a['state']['nested']['value'] = 99;
      (a['params']['values'] as List).add(2);
      return {'success': true, 'items': []};
    });
    expect(seen, [0, 0]);
    expect((args['state'] as Map)['nested'], {'value': 0});
    expect((args['params'] as Map)['values'], [1]);
  });
}
