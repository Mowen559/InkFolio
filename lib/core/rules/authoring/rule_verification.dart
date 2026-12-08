import 'dart:async';
import 'authoring_report.dart';
import 'authoring_run_context.dart';
import 'authoring_run_store.dart';
import 'rule_assertions.dart';
import 'rule_content.dart';

class RuleVerification {
  final AuthoringRunStore store;
  RuleVerification(this.store);
  Future<Map<String, dynamic>> run(
      {required Map<String, dynamic> rule,
      required Map<String, dynamic> args,
      required Map<String, dynamic> runtime,
      required Future<Map<String, dynamic>> Function(Map<String, dynamic>) execute}) async {
    final hash = RuleContent.hash(rule);
    final rawCases = args['cases'];
    if (rawCases != null && (rawCases is! List || rawCases.isEmpty || rawCases.length > 8)) {
      throw const AuthoringFailure('INVALID_CASES', '用例数量需为 1–8');
    }
    final cases = rawCases == null
        ? <Map<String, dynamic>>[
            {'id': 'default'}
          ]
        : (rawCases as List)
            .map((c) => RuleContent.decode(c) ?? (throw const AuthoringFailure('INVALID_CASES', '用例必须为对象')))
            .toList();
    final total = args['totalTimeoutMs'] ?? 60000;
    if (total is! int || total < 2000 || total > 120000) {
      throw const AuthoringFailure('INVALID_BUDGET', '总预算必须为 2000–120000ms');
    }
    final ids = <String>{};
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i];
      c['id'] = (c['id'] ?? c['caseId']) ?? 'case-${i + 1}';
      if (c['id'] is! String || !ids.add(c['id'])) throw const AuthoringFailure('INVALID_CASES', '用例 ID 必须唯一');
      final budget = c['timeoutMs'] ?? args['timeoutMs'] ?? 25000;
      if (budget is! int || budget < 2000 || budget > 60000) {
        throw const AuthoringFailure('INVALID_BUDGET', '单例预算必须为 2000–60000ms');
      }
      c['timeoutMs'] = budget;
    }
    final signature = RuleContent.hash({
      'contentHash': hash,
      'args': {...args}
        ..remove('requestId')
        ..remove('rule')
    });
    final registration = store.begin(args['requestId']?.toString(), signature, hash);
    if (!registration.fresh) return registration.run.completion.future;
    final run = registration.run;
    unawaited(_perform(run, rule, args, cases, total, runtime, execute).catchError((Object e) {
      run.finish({
        'success': false,
        'error': '$e',
        'verification': {'status': 'failed'},
        'stages': AuthoringReport.stages({
          'execution': {'status': 'failed'}
        })
      });
    }));
    return run.completion.future;
  }

  Future<void> _perform(
      AuthoringRun run,
      Map<String, dynamic> rule,
      Map<String, dynamic> args,
      List<Map<String, dynamic>> cases,
      int total,
      Map<String, dynamic> runtime,
      Future<Map<String, dynamic>> Function(Map<String, dynamic>) execute) async {
    final watch = Stopwatch()..start();
    final validation = AuthoringReport.validate(rule);
    final kind = validation['ruleKind'] as String;
    final executor = Map<String, dynamic>.from((runtime['executors'] as Map?)?[kind] as Map? ?? {});
    final results = <Map<String, dynamic>>[];
    final prior = <String, dynamic>{};
    var allCasesAsserted = true;
    var anyAssertionFailed = false;
    var anyAssertions = false;
    try {
      for (final c in cases) {
        if (watch.elapsedMilliseconds >= total) {
          results.add({'caseId': c['id'], 'status': 'not_run', 'code': 'BUDGET_EXHAUSTED'});
          continue;
        }
        if (validation['valid'] != true) {
          results.add({'caseId': c['id'], 'status': 'blocked', 'code': 'VALIDATION_FAILED'});
          continue;
        }
        if (executor['available'] != true) {
          results.add({'caseId': c['id'], 'status': 'blocked', 'code': 'ENGINE_UNAVAILABLE'});
          continue;
        }
        final options = RuleContent.copy({...args, ...c, 'rule': rule})..remove('cases');
        final entry = options['entry']?.toString() ?? 'home';
        if (kind == 'hiker' && !['home', 'search', 'detail', 'page'].contains(entry)) {
          results.add({'caseId': c['id'], 'status': 'blocked', 'code': 'ENTRY_UNSUPPORTED', 'entry': entry});
          continue;
        }
        final budget = (c['timeoutMs'] as int).clamp(1, total - watch.elapsedMilliseconds);
        final context = AuthoringRunContext(run.runId, c['id'] as String, run.log);
        try {
          final raw = await context.run(() => execute(options)).timeout(Duration(milliseconds: budget));
          final out = Map<String, dynamic>.from(raw)..remove('logs');
          final spec = RuleContent.decode(options['assertions']) ?? <String, dynamic>{};
          if (options['assertions'] != null && options['assertions'] is! Map) {
            throw const AuthoringFailure('INVALID_ASSERTION', 'assertions 必须为对象');
          }
          final data = out.containsKey('data') ? out['data'] : out['items'];
          final issues = out['success'] == true ? RuleAssertions.check(data, spec, prior) : <Map<String, dynamic>>[];
          final asserted = spec.isNotEmpty;
          anyAssertions |= asserted;
          if (!asserted) allCasesAsserted = false;
          if (asserted && (out['success'] != true || issues.isNotEmpty)) anyAssertionFailed = true;
          prior[c['id']] = data;
          results.add({
            ...out,
            'caseId': c['id'],
            'entry': kind == 'hiker' ? entry : out['pipeline'],
            'status': out['success'] == true ? 'passed' : 'failed',
            'assertions': {
              'status': !asserted
                  ? 'not_run'
                  : issues.isEmpty
                      ? 'passed'
                      : 'failed',
              'diagnostics': issues.map((d) => {...d, 'entry': entry, 'contentHash': run.contentHash}).toList()
            }
          });
        } on TimeoutException {
          results.add({
            'caseId': c['id'],
            'status': 'failed',
            'code': 'TIMEOUT',
            'cancelled': false,
            'lateResultsIgnored': true
          });
          if (c['assertions'] != null || args['assertions'] != null) { anyAssertions = true; anyAssertionFailed = true; } else { allCasesAsserted = false; }
        } on AuthoringFailure catch (e) {
          results.add({'caseId': c['id'], 'status': 'failed', 'code': e.code, 'error': e.message});
          if (c['assertions'] != null || args['assertions'] != null) { anyAssertions = true; anyAssertionFailed = true; } else { allCasesAsserted = false; }
        } catch (e) {
          results.add({'caseId': c['id'], 'status': 'failed', 'code': 'EXECUTION_FAILED', 'error': '$e'});
          if (c['assertions'] != null || args['assertions'] != null) { anyAssertions = true; anyAssertionFailed = true; } else { allCasesAsserted = false; }
        } finally {
          context.active = false;
        }
      }
      final passed = results.isNotEmpty && results.every((r) => r['status'] == 'passed');
      final blocked = results.any((r) => r['status'] == 'blocked');
      final assertions = anyAssertionFailed
          ? 'failed'
          : !anyAssertions
              ? 'not_run'
              : allCasesAsserted
                  ? 'passed'
                  : 'partial';
      final execution = passed
          ? 'passed'
          : blocked
              ? 'blocked'
              : 'failed';
      final single = cases.length == 1 ? ({...results.first}..remove('status')) : <String, dynamic>{};
      run.finish({
        ...single,
        ...validation,
        'success': passed,
        'runId': run.runId,
        'durationMs': watch.elapsedMilliseconds,
        'cases': results,
        'executor': executor,
        'platform': runtime['platform'],
        'isolation': 'run-context',
        'logs': run.logs,
        'stages': AuthoringReport.stages({
          'validation': {'status': validation['valid'] == true ? 'passed' : 'failed'},
          'execution': {'status': execution},
          'assertions': {'status': assertions}
        }),
        'verification': {
          'status': !passed || assertions == 'failed'
              ? 'failed'
              : assertions == 'passed'
                  ? 'passed'
                  : 'not_run',
          'coveredCases': results.where((r) => r['status'] == 'passed').map((r) => r['caseId']).toList(),
          'uncovered': [
            'unrequested-entries',
            if (anyAssertions && !allCasesAsserted) 'unasserted-cases',
            'lazy',
            'android-device',
            'native-decode',
          ]
        }
      });
    } catch (e) {
      run.finish({
        ...validation,
        'success': false,
        'error': '$e',
        'cases': results,
        'verification': {'status': 'failed'},
        'stages': AuthoringReport.stages({
          'execution': {'status': 'failed'}
        })
      });
    }
  }
}
