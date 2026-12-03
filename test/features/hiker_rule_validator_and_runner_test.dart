import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_dev_guide.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_normalizer.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_validator.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('HikerRuleNormalizer', () {
    test('creates neutral empty draft without third-party business code', () {
      final draft = HikerRuleNormalizer.createEmptyDraft(group: '测试组');
      expect(draft.title, isEmpty);
      expect(draft.url, 'hiker://empty');
      expect(draft.colType, 'movie_3');
      expect(draft.group, '测试组');
      expect(draft.findRule, 'js:\nsetResult([]);');
      expect(draft.pages, '[]');
      expect(HikerRuleNormalizer.bumpVersion(draft.version), '1');
      expect(HikerRuleNormalizer.bumpVersion('4'), '5');
    });

    test('normalizes aliases, integer version, pages list and extra fields', () {
      final res = HikerRuleNormalizer.normalizeFromMap({
        'rule_name': '沙箱自测插件',
        'version': '3.0',
        'findRule': 'js:\nsetResult([]);',
        'search_find': 'js:\nsetResult([]);',
        'pre_rule': 'MY_HOME = "https://example.invalid";',
        'area_name': '全部&测试',
        'area_url': '0&1',
        'pages': [
          {'name': '二级', 'path': 'erji', 'rule': 'js:\nsetResult([]);'}
        ],
      });

      expect(res.rule.title, '沙箱自测插件');
      expect(res.rule.id, isNotEmpty);
      expect(res.rule.version, '3');
      expect(res.normalizedMap['version'], 3);
      expect(res.normalizedMap['area_name'], '全部&测试');
      expect(res.normalizedMap['searchFind'], 'js:\nsetResult([]);');
      expect(res.normalizedMap['preRule'], 'MY_HOME = "https://example.invalid";');
      final decodedPages = HikerRuleNormalizer.parsePages(res.rule.pages);
      expect(decodedPages.length, 1);
      expect(decodedPages.first.path, 'erji');
    });
  });

  group('HikerRuleValidator', () {
    test('detects missing required fields and unbalanced JS brackets', () {
      final result = HikerRuleValidator.validateMap({
        'title': '',
        'url': '',
        'find_rule': 'js:\nconst a = [1, 2;\nsetResult([]);',
        'pages': jsonEncode([
          {'name': 'broken', 'path': '', 'rule': 'js:\nfunction test( {'}
        ]),
      });

      expect(result.valid, isFalse);
      final fields = result.errors.map((e) => e.field).toList();
      expect(fields, contains('title'));
      expect(fields, contains('url'));
      expect(fields, contains('find_rule'));
      expect(fields, contains('pages[0].path'));
    });

    test('ignores brackets inside comments and template strings and warns when setResult is absent', () {
      final result = HikerRuleValidator.validateMap({
        'title': '合法模板规则',
        'url': 'hiker://empty',
        'find_rule': '''js:
// 注释里的 ( [ 不应误判
const msg = "字符串里的 { 也不算";
const tpl = `模板插值 \${1 + (2 * 3)} 完成`;
/* 多行注释 } ] */
log(tpl);
''',
      });

      expect(result.valid, isTrue);
      expect(result.errors, isEmpty);
      expect(
        result.warnings.any((w) => w.field == 'find_rule' && w.message.contains('setResult')),
        isTrue,
      );
    });

    test('handles JS regex literals containing quotes, brackets and escaped slashes without false positives', () {
      final result = HikerRuleValidator.validateMap({
        'title': '正则字面量测试',
        'url': 'hiker://empty',
        'find_rule': r'''js:
var s = "a'b\"c";
s = s.replace(/'/g, "&#39;").replace(/"/g, '&quot;');
s = s.replace(/[\\/:*?"<>|]/g, '');
if (/^hiker:\/\/|^\/storage\//.test(s) && !/^\s*[\[{]/.test(s)) {
  var m = s.match(/\[([^\]]+)\]/);
  var k = s.match(/frodotk(?:_db)?="([^"]*?)"/);
  var ratio = (100 / 2) / 5;
  setResult([{ title: String(ratio + (m ? m[1] : '') + (k ? k[1] : '')) }]);
} else {
  setResult([]);
}
''',
      });

      expect(result.valid, isTrue);
      expect(result.errors, isEmpty);
    });
  });

  group('HikerRuleDraftRunner', () {
    setUp(() => HikerDebugConsole.instance.clear());

    test('dispatches home/search/detail/page drafts and slices new console logs without DB writes', () async {
      HikerDebugConsole.instance.record(ruleTitle: '其它规则', message: '历史旧日志');

      final draft = HikerRule(
        id: '',
        title: '草稿试跑测试',
        author: 'tester',
        version: '1',
        url: 'https://example.invalid/list?p=fypage',
        colType: 'movie_3',
        findRule: 'js:\nsetResult([{title:"首页条目"}]);',
        searchUrl: 'hiker://empty##**##fypage',
        searchFind: 'js:\nsetResult([{title:"搜索结果"}]);',
        detailFindRule: 'js:\nsetResult([{title:"详情条目"}]);',
        pages: jsonEncode([
          {'name': '子页', 'path': 'custom', 'rule': 'js:\nsetResult([{title:"子页条目"}]);'}
        ]),
      );

      final homeRes = await HikerRuleDraftRunner.runDraft(
        rule: draft,
        entry: HikerDraftEntry.home,
        page: 2,
        sandboxExecutor: ({
          required rule,
          required entry,
          required currentUrl,
          required codeToExecute,
          required page,
          required keyword,
          required initialPageParams,
          required timeout,
        }) async {
          HikerDebugConsole.instance.record(ruleTitle: rule.title, message: 'home url=$currentUrl');
          return [RuleItem(title: '首页条目', url: currentUrl)];
        },
      );
      expect(homeRes.success, isTrue);
      expect(homeRes.resolvedUrl, 'https://example.invalid/list?p=2');
      expect(homeRes.items.single.title, '首页条目');
      expect(homeRes.logs.length, 1);
      expect(homeRes.logs.single, contains('home url=https://example.invalid/list?p=2'));
      expect(homeRes.logs.single, isNot(contains('历史旧日志')));

      final searchRes = await HikerRuleDraftRunner.runDraft(
        rule: draft,
        entry: HikerDraftEntry.search,
        keyword: '测试关键词',
        sandboxExecutor: ({
          required rule,
          required entry,
          required currentUrl,
          required codeToExecute,
          required page,
          required keyword,
          required initialPageParams,
          required timeout,
        }) async {
          expect(currentUrl, 'hiker://empty##测试关键词##1');
          return [RuleItem(title: '搜:$keyword')];
        },
      );
      expect(searchRes.success, isTrue);
      expect(searchRes.items.single.title, '搜:测试关键词');

      final pageRes = await HikerRuleDraftRunner.runDraft(
        rule: draft,
        entry: HikerDraftEntry.page,
        pagePath: 'hiker://page/custom?id=9',
        sandboxExecutor: ({
          required rule,
          required entry,
          required currentUrl,
          required codeToExecute,
          required page,
          required keyword,
          required initialPageParams,
          required timeout,
        }) async {
          expect(codeToExecute, contains('子页条目'));
          return [RuleItem(title: '子页完成')];
        },
      );
      expect(pageRes.success, isTrue);
      expect(pageRes.items.single.title, '子页完成');
    });

    test('provides neutral dev guide payload', () {
      final guide = HikerRuleDevGuide.toGuidePayload();
      expect((guide['colTypes'] as List).length, greaterThanOrEqualTo(30));
      expect(guide['ruleFields'], isA<Map<String, dynamic>>());
      expect(guide['globalsAndApis'], isA<Map<String, dynamic>>());
    });
  });
}
