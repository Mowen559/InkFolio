import 'dart:convert';
import '../deep_app_draft_runner.dart';
import 'authoring_report.dart';
import 'authoring_run_store.dart';
import 'rule_commit_repository.dart';
import 'rule_content.dart';
import 'rule_draft_patch.dart';
import 'rule_editable.dart';

class RuleSafeSave {
  final RuleCommitRepository repository;
  final AuthoringRunStore runs;
  RuleSafeSave(this.repository, this.runs);

  Future<Map<String, dynamic>> save(Map<String, dynamic> args) async {
    final key = args['idempotencyKey']?.toString() ??
        'save-${DateTime.now().microsecondsSinceEpoch}';
    if (key.isEmpty || key.length > 256) {
      throw const AuthoringFailure('INVALID_ARGS', '幂等键需为 1–256 字符');
    }
    if (args['receiptOnly'] == true) {
      if (args['idempotencyKey'] == null) {
        throw const AuthoringFailure('INVALID_ARGS', '查询回执必须提供幂等键');
      }
      if (args['rule'] != null ||
          args['intent'] != null ||
          args['targetRuleId'] != null) {
        throw const AuthoringFailure('INVALID_ARGS', '回执查询不能携带写入参数');
      }
      return repository.lookup(key);
    }
    Map<String, dynamic>? raw = RuleContent.decode(args['rule']);
    if (raw == null && args['ops'] is List) {
      final target = args['targetRuleId']?.toString() ?? '';
      final expected = args['expectedContentHash']?.toString() ?? '';
      if (target.isEmpty || expected.isEmpty) {
        throw const AuthoringFailure(
            'PRECONDITION_REQUIRED', '增量保存需提供 targetRuleId 与 expectedContentHash');
      }
      final existing = await repository.read(target);
      if (existing == null) {
        throw const AuthoringFailure('TARGET_NOT_FOUND', '更新目标不存在，请重新读取');
      }
      final baseRule = RuleEditable.project(existing);
      final patched = RuleDraftPatch.apply(baseRule, expected, args['ops'] as List);
      raw = Map<String, dynamic>.from(patched['rule'] as Map);
    }
    if (raw == null) throw const AuthoringFailure('INVALID_ARGS', '缺少有效 rule');
    final validation = AuthoringReport.validate(raw);
    if (validation['valid'] != true ||
        (args['strictWarnings'] == true &&
            (validation['warnings'] as List).isNotEmpty)) {
      throw AuthoringFailure('INVALID_ARGS', '规则静态校验未通过', validation);
    }
    final target = args['targetRuleId']?.toString();
    final expected = args['expectedContentHash']?.toString();
    final intent =
        args['intent']?.toString() ?? (target != null ? 'update' : 'auto');
    if (!['create', 'update', 'auto'].contains(intent)) {
      throw const AuthoringFailure('INVALID_ARGS', '不支持的保存意图');
    }
    if (intent == 'update' &&
        (target == null ||
            target.isEmpty ||
            expected == null ||
            expected.isEmpty)) {
      throw const AuthoringFailure('PRECONDITION_REQUIRED',
          '请先 get_rule，再携带 targetRuleId 与 expectedContentHash 更新');
    }
    if (intent == 'create' && (target != null || expected != null)) {
      throw const AuthoringFailure('INVALID_ARGS', '新建不能携带更新基线');
    }
    if (target != null &&
        (target.isEmpty || expected == null || expected.isEmpty)) {
      throw const AuthoringFailure('PRECONDITION_REQUIRED', '更新缺少有效目标或基线');
    }
    final deep = DeepAppDraftRunner.isDeepAppPayload(raw);
    final entity = deep
        ? DeepAppDraftRunner.wrapAsHostRule(raw,
            existingId: target,
            group: args['group']?.toString(),
            encodedSourceJson: jsonEncode(raw))
        : RuleEditable.normalize(raw, targetId: target)
            .copyWith(group: args['group']?.toString());
    final normalized = RuleEditable.project(entity);
    final inputHash = RuleContent.hash(raw),
        committedHash = RuleContent.hash(normalized);
    final signature = RuleContent.hash({
      'intent': intent,
      'targetRuleId': target,
      'inputContentHash': inputHash,
      'group': args['group']
    });
    final existing = await repository.lookup(key);
    if (existing['state'] == 'expired') {
      throw const AuthoringFailure('RECEIPT_EXPIRED', '提交回执已过期，请先读取当前内容');
    }
    if (existing['state'] == 'committed') {
      if (existing['inputSignature'] != signature) {
        throw const AuthoringFailure('IDEMPOTENCY_CONFLICT', '同幂等键不能提交不同内容');
      }
      return _reconcile(
          Map<String, dynamic>.from(existing['receipt'] as Map), key);
    }
    final evidenceId = args['runId']?.toString();
    Map<String, dynamic>? evidence;
    if (evidenceId != null) {
      final run = runs.find(evidenceId);
      if (run == null || run.active || run.contentHash != inputHash) {
        throw const AuthoringFailure(
            'EVIDENCE_MISMATCH', '运行证据不存在、未完成或属于另一版内容');
      }
      evidence = run.report;
    }
    final receipt = {
      'authoringContract': RuleContent.contract,
      'commitId': 'commit:$key',
      'idempotencyKey': key,
      'saved': true,
      'committed': true,
      'id': entity.id,
      'targetRuleId': entity.id,
      'title': entity.title,
      'version': int.tryParse(entity.version) ?? 1,
      'ruleKind': deep ? 'deep_app' : 'hiker',
      if (deep) 'appId': (raw['app'] as Map)['id'],
      'updatedExisting': target != null,
      'inputContentHash': inputHash,
      'committedContentHash': committedHash,
      'contentHash': committedHash,
      'normalizedRule': normalized,
      'normalizationChanges': RuleEditable.changes(raw, normalized),
      'warnings': validation['warnings'],
      'readback': 'pending',
      'refresh': 'pending',
      'stages': AuthoringReport.stages({
        'validation': {'status': 'passed'},
        'persistence': {'status': 'passed'}
      }),
      'inputVerification': evidence?['verification'] ?? {'status': 'not_run'},
      'committedVerification': inputHash == committedHash
          ? (evidence?['verification'] ?? {'status': 'not_run'})
          : {'status': 'not_run', 'reason': 'NORMALIZED_CONTENT_CHANGED'},
      'verification': {'status': 'not_run', 'reason': '保存不等于运行通过'},
    };
    final result = await repository.commit(RuleCommit(
        rule: entity,
        packageJson: deep ? raw : null,
        targetId: target,
        expectedHash: expected,
        intent: intent,
        key: key,
        signature: signature,
        receipt: receipt));
    if (!result.fresh) return result.receipt;
    final output = {...result.receipt};
    try {
      await repository.refresh(entity, deep ? raw : null);
      output['refresh'] = 'passed';
    } catch (e) {
      output['refresh'] = 'blocked';
      output['refreshError'] = '${e.runtimeType}';
    }
    try {
      final read = await repository.read(entity.id);
      output['readback'] = read != null &&
              RuleContent.hash(RuleEditable.project(read)) == committedHash
          ? 'passed'
          : 'mismatch';
    } catch (_) {
      output['readback'] = 'unknown';
    }
    try {
      await repository.updateReceipt(key, output);
    } catch (_) {
      output['receiptRefresh'] = 'unknown';
    }
    return output;
  }

  Future<Map<String, dynamic>> _reconcile(
      Map<String, dynamic> receipt, String key) async {
    if (receipt['refresh'] == 'passed' && receipt['readback'] == 'passed') {
      return receipt;
    }
    final out = {...receipt};
    try {
      final current = await repository.read(receipt['id'] as String);
      if (current == null ||
          RuleContent.hash(RuleEditable.project(current)) !=
              receipt['committedContentHash']) {
        out['readback'] = 'mismatch';
      } else {
        out['readback'] = 'passed';
        if (out['refresh'] != 'passed') {
          try {
            await repository.refresh(
                current,
                current.isDeepApp
                    ? RuleContent.decode(current.sourceJson)
                    : null);
            out['refresh'] = 'passed';
          } catch (_) {
            out['refresh'] = 'blocked';
          }
        }
      }
      await repository.updateReceipt(key, out);
    } catch (_) {
      out['readback'] = 'unknown';
    }
    return out;
  }
}
