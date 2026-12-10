import '../deep_app_draft_runner.dart';
import '../deep_app_rule_validator.dart';
import '../hiker_rule_normalizer.dart';
import '../hiker_rule_validator.dart';
import 'rule_content.dart';

class AuthoringReport {
  static Map<String, dynamic> stages([Map<String, dynamic> overrides = const {}]) => {
        for (final key in ['validation', 'execution', 'assertions', 'preview', 'persistence'])
          key: overrides[key] ?? {'status': 'not_run'},
      };

  static Map<String, dynamic> identity(Map<String, dynamic> rule) => {
        'authoringContract': RuleContent.contract,
        'contentHash': RuleContent.hash(rule),
        'ruleKind': DeepAppDraftRunner.isDeepAppPayload(rule) ? 'deep_app' : 'hiker',
      };

  static Map<String, dynamic> validate(Map<String, dynamic> rule) {
    final hash = RuleContent.hash(rule);
    final deep = DeepAppDraftRunner.isDeepAppPayload(rule);
    final result = deep
        ? DeepAppRuleValidator.validatePackageMap(rule).toJson()
        : HikerRuleValidator.validateMap(
                HikerRuleNormalizer.normalizeFromMap(rule, generateIdIfMissing: false).normalizedMap)
            .toJson();
    final errors = List<dynamic>.from(result['errors'] as List? ?? []);
    if (deep && rule['dslContract'] != null && !['v1', 'v2', 'v3'].contains(rule['dslContract'])) {
      errors.add(
          {'field': 'dslContract', 'severity': 'error', 'message': '不支持的 DSL 协议版本', 'code': 'VERSION_UNSUPPORTED'});
    }
    final valid = errors.isEmpty;
    final diagnostics = <Map<String, dynamic>>[];
    for (final raw in [...errors, ...List<dynamic>.from(result['warnings'] as List? ?? [])]) {
      final issue = Map<String, dynamic>.from(raw as Map);
      final field = '${issue['field'] ?? issue['path'] ?? ''}';
      diagnostics.add({
        ...issue,
        'code': issue['code'] ?? (issue['severity'] == 'warning' ? 'RULE_WARNING' : 'RULE_INVALID'),
        'path': field.startsWith('/') ? field : '/${field.replaceAll('~', '~0').replaceAll('/', '~1')}',
        'contentHash': hash,
        'entry': null,
        'line': null,
        'column': null,
        'hint': '根据字段契约修复后，对新内容重新校验与试跑',
      });
    }
    return {
      ...result,
      ...identity(rule),
      'valid': valid,
      'errors': errors,
      'diagnostics': diagnostics,
      'stages': stages({
        'validation': {'status': valid ? 'passed' : 'failed'}
      }),
      'verification': {
        'status': 'not_run',
        'uncovered': ['runtime', 'preview', 'native-decode']
      },
    };
  }
}
