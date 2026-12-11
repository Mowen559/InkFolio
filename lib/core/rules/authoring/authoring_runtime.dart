import 'dart:io';
import '../../engine/js_engine/js_engine_runtime_factory.dart';
import 'rule_content.dart';

class AuthoringRuntime {
  static Map<String, dynamic>? _cached;
  static DateTime? _probedAt;
  static Future<Map<String, dynamic>> probe() async {
    if (_cached != null && DateTime.now().difference(_probedAt!) < const Duration(minutes: 5)) return _cached!;
    var available = false;
    String? reason;
    try {
      final runtime = JsEngineRuntimeFactory.createSafeJsRuntime();
      try {
        available = runtime.evaluate('1+1').stringResult == '2';
      } finally {
        runtime.dispose();
      }
    } catch (e) {
      reason = '原生 JS 运行时未就绪: ${e.runtimeType}';
    }
    _probedAt = DateTime.now();
    return _cached = describe(hiker: available, deepApp: true, mode: 'actual', reason: reason);
  }

  static Map<String, dynamic> describe(
          {required bool hiker, required bool deepApp, String mode = 'fixture', String? reason}) =>
      {
        'authoringContract': RuleContent.contract,
        'schemaRevision': 1,
        'platform': 'flutter-${Platform.operatingSystem}',
        'ruleKinds': ['hiker', 'deep_app'],
        'dslVersions': ['v1', 'v2', 'v3'],
        'executors': {
          'hiker': {
            'id': 'hiker-isolate',
            'version': 'unknown',
            'implemented': true,
            'available': hiker,
            'mode': mode,
            'entries': ['home', 'search', 'detail', 'page'],
            if (reason != null) 'reason': reason
          },
          'deep_app': {
            'id': 'dsl-isolate',
            'version': 'unknown',
            'implemented': true,
            'available': deepApp,
            'mode': mode,
            'entries': ['pipeline']
          },
        },
        'limits': {
          'maxRuleBytes': RuleContent.maxBytes,
          'maxPatchOps': 64,
          'maxCases': 8,
          'caseTimeoutMs': 25000,
          'maxCaseTimeoutMs': 60000,
          'totalTimeoutMs': 60000,
          'maxTotalTimeoutMs': 120000,
          'transportGraceMs': 5000,
          'maxReceipts': 32,
          'receiptTtlSeconds': 900
        },
        'unverified': ['android-device', 'third-party-site', 'native-decode', 'lazy'],
        'guides': [
          'deepcloud://docs/rule-dev-workflow',
          'deepcloud://docs/hiker-rule-quickstart',
          'deepcloud://docs/deep-app-dsl-quickstart'
        ],
        'legacy': {'hikerHttp': 'legacy-unprotected', 'independentHikerMcp': 'legacy-unprotected'},
      };
}
