import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_content.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_report.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_draft_patch.dart';

void main() {
  Map<String, dynamic> rule() => {
        'title': '中立规则',
        'url': 'https://example.invalid/',
        'version': 1,
        'find_rule': 'js: setResult([]);',
        'custom': {
          'a': [1, 2],
          'script': '原文\r\n'
        }
      };
  test('跨语言规范 JSON 和 SHA256 golden', () {
    final fixtures = jsonDecode(File('../packages/rule-authoring/hash-fixtures.json').readAsStringSync()) as List;
    for (final f in fixtures) {
      expect(RuleContent.canonical(f['value']), f['canonical']);
      expect(RuleContent.hash(f['value']), f['hash']);
    }
  });
  test('哈希不改源码、不生成身份，禁止不精确整数', () {
    final r = rule();
    final before = jsonEncode(r);
    RuleContent.hash(r);
    expect(jsonEncode(r), before);
    expect(r.containsKey('id'), false);
    expect(RuleContent.hash('a\r\n'), isNot(RuleContent.hash('a\n')));
    expect(() => RuleContent.hash(9007199254740992), throwsA(isA<AuthoringFailure>()));
  });
  test('A04 静态失败与其余未运行状态分开', () {
    final report = AuthoringReport.validate({...rule(), 'find_rule': 'js: setResult(['});
    expect(report['valid'], false);
    expect(report['stages']['validation']['status'], 'failed');
    expect(report['stages']['execution']['status'], 'not_run');
    expect(report['diagnostics'], isNotEmpty);
    expect(report['diagnostics'][0]['line'], isNull);
    expect(report['verification']['status'], 'not_run');
  });
  test('A16 局部补丁保留原对象、额外字段与脚本换行', () {
    final r = rule();
    final before = jsonEncode(r);
    final out = RuleDraftPatch.apply(r, RuleContent.hash(r), [
      {'op': 'replace', 'path': '/find_rule', 'value': 'js: setResult([{title:"ok"}]);'}
    ]);
    expect(jsonEncode(r), before);
    expect(out['rule']['custom'], r['custom']);
    expect(out['contentHash'], isNot(RuleContent.hash(r)));
    expect(out['changedPaths'], ['/find_rule']);
    expect(out['stages']['persistence']['status'], 'not_run');
  });
  test('A17 补丁中途失败整批回滚', () {
    final r = rule();
    final hash = RuleContent.hash(r);
    expect(
        () => RuleDraftPatch.apply(r, hash, [
              {'op': 'replace', 'path': '/title', 'value': '改名'},
              {'op': 'remove', 'path': '/missing'}
            ]),
        throwsA(isA<AuthoringFailure>()));
    expect(RuleContent.hash(r), hash);
  });
  test('A17 过期基线不应用补丁', () {
    final r = rule();
    expect(
        () => RuleDraftPatch.apply(r, 'stale', [
              {'op': 'replace', 'path': '/title', 'value': '新'}
            ]),
        throwsA(isA<AuthoringFailure>().having((e) => e.code, 'code', 'CONTENT_CONFLICT')));
  });
  for (final path in ['/id', '/app', '/app/id', '/kind', '/__proto__/x', '/custom/constructor', '']) {
    test('拒绝身份或非法路径 $path', () {
      final r = rule();
      expect(
          () => RuleDraftPatch.apply(r, RuleContent.hash(r), [
                {'op': 'add', 'path': path, 'value': 3}
              ]),
          throwsA(isA<AuthoringFailure>()));
    });
  }
  test('数组 add/remove/test 与指针转义', () {
    final r = rule();
    r['a/b'] = {'~key': 1};
    final out = RuleDraftPatch.apply(r, RuleContent.hash(r), [
      {'op': 'test', 'path': '/a~1b/~0key', 'value': 1},
      {'op': 'add', 'path': '/custom/a/-', 'value': 3},
      {'op': 'remove', 'path': '/custom/a/0'}
    ]);
    expect(out['rule']['custom']['a'], [2, 3]);
  });
}
