import 'dart:convert';
import 'package:deepcloud_mobile/core/dsl/dsl_package_linter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('valid minimal v3 package passes with zero errors', () {
    final raw = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'ok-demo', 'name': 'Demo', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'brandAccent': 'ocean'},
      'pages': {
        'home': {
          'state': {'title': 'Hello'},
          'root': {
            'type': 'Page',
            'style': {'padding': 'md', 'gap': 12},
            'children': [
              {
                'type': 'Text',
                'props': {'text': r'${state.title}'},
              },
            ],
          },
        },
      },
    });
    final report = DslPackageLinter.lintJson(raw);
    expect(report.isValid, isTrue);
    expect(report.errorCount, 0);
  });

  test('detects forbidden color, forbidden style property, unbound pipeline, and proto key', () {
    final raw = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'bad-demo', 'name': 'Bad', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'missingPipe'},
          ],
          'root': {
            'type': 'Page',
            'children': [
              {
                'type': 'Switch',
                'cases': {'a': {'type': 'Text'}},
              },
              {
                'type': 'Text',
                'style': {'color': '#ff0000', 'tone': 'rgba(0,0,0,0.5)'},
                'props': {'text': r'${item.__proto__.pollute}'},
              },
              {
                'type': 'Text',
                'props': {'text': r'${unknownRoot.val}'},
              },
            ],
          },
        },
      },
    });
    final report = DslPackageLinter.lintJson(raw);
    final codes = report.issues.map((e) => e.code).toSet();
    expect(codes, contains('FORBIDDEN_STYLE_PROPERTY'));
    expect(codes, contains('FORBIDDEN_COLOR_OR_CSS_LITERAL'));
    expect(codes, contains('UNBOUND_PIPELINE_REFERENCE'));
    expect(codes, contains('FORBIDDEN_PROTO_KEY'));
    expect(codes, contains('UNKNOWN_EXPRESSION_ROOT'));
    expect(codes, contains('SUSPECTED_SWITCH_AS_CONTROL_FLOW'));
  });

  test('invalid JSON returns INVALID_JSON_SYNTAX without throwing', () {
    final report = DslPackageLinter.lintJson('{ broken json');
    expect(report.isValid, isFalse);
    expect(report.errors.first.code, 'INVALID_JSON_SYNTAX');
  });

  test('detects component cycle and missing entry page', () {
    final raw = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'cycle-demo', 'name': 'Cycle', 'version': 1, 'entryPage': 'missing'},
      'components': {
        'A': {'root': {'type': 'custom:B'}},
        'B': {'root': {'type': 'custom:A'}},
      },
      'pages': {
        'home': {'root': {'type': 'Page'}},
      },
    });
    final report = DslPackageLinter.lintJson(raw);
    final codes = report.issues.map((e) => e.code).toSet();
    expect(codes, contains('MISSING_ENTRY_PAGE'));
    expect(codes, contains('COMPONENT_DEPTH_EXCEEDED'));
  });
}
