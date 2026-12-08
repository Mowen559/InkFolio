import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/hiker_js_formatter.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_normalizer.dart';
import 'package:deepcloud_mobile/core/rules/rule_draft_history_store.dart';
import 'package:deepcloud_mobile/core/workbench/code_language.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_code_fullscreen_editor.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_editor_pages_tab.dart';
import 'package:deepcloud_mobile/presentation/pages/workbench/code_editor_actions.dart';
import 'package:deepcloud_mobile/presentation/pages/workbench/code_syntax_controller.dart';

void main() {
  group('HikerJsFormatter & CodeSyntaxController parity', () {
    test('formats minified JS while preserving js: header and literals', () {
      const src = 'js:var s="a;b{1}";var re=/x;y/g;if(s){for(var i=0;i<2;i++){log(s);}setResult([]);}else{log(0);}';
      final out = CodeEditorActions.formatCode(src, CodeLanguage.javascript);
      expect(out.startsWith('js:\n'), isTrue);
      expect(out.contains('"a;b{1}"'), isTrue);
      expect(out.contains('/x;y/g'), isTrue);
      expect(out.contains('  for(var i=0;i<2;i++) {\n    log(s);\n  }'), isTrue);
      expect(out.contains('} else {\n  log(0);\n}'), isTrue);
    });

    test('extracts unique subpage refs and lazy action specs', () {
      const script = 'eval(JSON.parse(request("hiker://page/hs")).rule);\nvar cfg = \$.require("hiker://page/Config");\nvar dup = \$.require("hs?v=1");';
      expect(HikerJsFormatter.extractPageRefs(script), ['hs', 'Config']);

      final lazy = HikerJsFormatter.extractLazyAction('https://example.invalid/ep1@lazyRule=.js:return input + "#ok";');
      expect(lazy, isNotNull);
      expect(lazy!.inputUrl, 'https://example.invalid/ep1');
      expect(lazy.actionCode, 'js:\nreturn input + "#ok";');
    });

    test('skips heavy regex highlighting when text exceeds 80KB threshold', () {
      final ctrl = CodeSyntaxController(
        language: CodeLanguage.javascript,
        text: 'var x = 1;\n' * 8000,
      );
      expect(ctrl.text.length, greaterThan(CodeSyntaxController.maxHighlightChars));
      final span = ctrl.buildTextSpan(
        context: _FakeBuildContext(),
        withComposing: false,
      );
      expect(span.children, isNull);
      expect(span.toPlainText(), ctrl.text);
      ctrl.dispose();
    });
  });

  group('HikerRuleDraftRunner action & RuleDraftHistoryStore', () {
    test('parses and resolves action entry with @lazyRule=.js: prefix', () {
      expect(HikerRuleDraftRunner.parseEntry('action'), HikerDraftEntry.action);
      expect(HikerRuleDraftRunner.parseEntry('lazy'), HikerDraftEntry.action);

      final rule = HikerRule(
        id: 'r1',
        title: '测试规则',
        url: 'https://example.invalid',
      );
      final resolved = HikerRuleDraftRunner.resolveDraftInvocation(
        rule: rule,
        entry: HikerDraftEntry.action,
        targetUrl: 'https://example.invalid/video/1',
        actionCode: '@lazyRule=.js:return input;',
      );
      expect(resolved.error, isNull);
      expect(resolved.currentUrl, 'https://example.invalid/video/1');
      expect(resolved.codeToExecute, 'js:\nreturn input;');
    });

    test('records, deduplicates, loads, and clears local draft snapshots', () {
      final tmp = Directory.systemTemp.createTempSync('deepcloud-history-test-');
      RuleDraftHistoryStore.directoryOverride = tmp;
      addTearDown(() {
        RuleDraftHistoryStore.directoryOverride = null;
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final key = RuleDraftHistoryStore.scopeKey(ruleId: 'yezi_test');
      RuleDraftHistoryStore.clear(key);
      RuleDraftHistoryStore.record(key, title: '椰子', jsonText: '{"title":"椰子","version":1}');
      RuleDraftHistoryStore.record(key, title: '椰子', jsonText: '{"title":"椰子","version":1}');
      RuleDraftHistoryStore.record(key, title: '椰子', jsonText: '{"title":"椰子","version":2}');

      final list = RuleDraftHistoryStore.load(key);
      expect(list.length, 2);
      expect(list.first.json, '{"title":"椰子","version":2}');

      RuleDraftHistoryStore.clear(key);
      expect(RuleDraftHistoryStore.load(key), isEmpty);
    });
  });

  group('Editor widgets: line gutter, page jump, and subpage filter', () {
    testWidgets('fullscreen editor renders line numbers and jumps on page ref tap', (tester) async {
      String? jumpedTo;
      await tester.pumpWidget(MaterialApp(
        home: RuleCodeFullscreenEditor(
          fieldName: 'find_rule',
          fieldLabel: '首页规则',
          initialCode: 'js:\n\$.require("hs");\nsetResult([]);',
          availablePagePaths: const ['hs', 'Config'],
          onJumpToPage: (p) => jumpedTo = p,
        ),
      ));

      expect(find.text('首页规则 (3行)'), findsOneWidget);
      expect(find.text('1\n2\n3'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'hs'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'hs'));
      await tester.pumpAndSettle();
      expect(jumpedTo, 'hs');
    });

    testWidgets('pages tab filters subpages by keyword', (tester) async {
      final pages = [
        const HikerSubPageDraft(name: '函数库', path: 'hs', rule: '// a'),
        const HikerSubPageDraft(name: '二级详情', path: 'erji', rule: '// b'),
        const HikerSubPageDraft(name: '配置中心', path: 'Config', rule: '// c'),
      ];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RuleEditorPagesTab(
            pages: pages,
            onPagesChanged: (_) {},
          ),
        ),
      ));

      expect(find.text('函数库  ·  hs'), findsOneWidget);
      expect(find.text('二级详情  ·  erji'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('rule_pages_filter_input')), 'erji');
      await tester.pump();
      expect(find.text('函数库  ·  hs'), findsNothing);
      expect(find.text('二级详情  ·  erji'), findsOneWidget);
    });
  });
}

class _FakeBuildContext extends Element {
  _FakeBuildContext() : super(const SizedBox.shrink());
  @override
  bool get debugDoingBuild => false;
}
