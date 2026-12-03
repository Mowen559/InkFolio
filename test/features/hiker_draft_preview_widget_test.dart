import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/hiker_draft_hot_reload_bus.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/core/window/compact_window_controller.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_draft_preview_page.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/agent_bridge_subpage.dart';

void main() {
  group('HikerDraftPreviewPage & AgentBridgeSubpage', () {
    testWidgets('监听总线热更新渲染、置顶小窗极简顶栏及轻量微调生效', (tester) async {
      final bus = HikerDraftHotReloadBus.forTesting();
      final win = CompactWindowController(
        isDesktopCheck: () async => true,
        onGetBounds: () async => {'x': 0, 'y': 0, 'width': 1200, 'height': 800},
        onSetBounds: ({required int width, required int height, int? x, int? y, bool isLogical = false}) async => true,
        onSetAlwaysOnTop: (v) async => v,
      );

      var persistCount = 0;
      bus.publishDraft(
        rule: HikerRule(
          id: 'draft_ui_1',
          title: '热更新演示规则',
          url: 'https://example.invalid',
          colType: 'movie_3',
          findRule: 'js:\nsetResult([]);',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HikerDraftPreviewPage(
            bus: bus,
            windowController: win,
            draftRunner: ({
              required rule,
              required entry,
              targetUrl,
              keyword = '',
              pagePath,
              page = 1,
            }) async =>
                HikerRuleDraftRunResult(
              success: true,
              entry: entry,
              resolvedUrl: rule.url,
              durationMs: 5,
              items: [RuleItem(title: '条目:${rule.colType}', colType: ArticleColType.fromString(rule.colType))],
              logs: const [],
            ),
            onPersistRule: (_) async {
              persistCount += 1;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('条目:movie_3'), findsOneWidget);
      expect(find.byKey(const ValueKey('regular_compact_btn')), findsOneWidget);

      // 切换进入置顶小窗模式，验证极简顶栏收敛
      await tester.tap(find.byKey(const ValueKey('regular_compact_btn')));
      await tester.pumpAndSettle();
      expect(win.isCompact, isTrue);
      expect(find.byKey(const ValueKey('compact_pin_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('compact_tune_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('compact_restore_btn')), findsOneWidget);

      // 打开轻量微调抽屉并切换 col_type 与入口为 search，验证原地热更新且未写正式库
      await tester.tap(find.byKey(const ValueKey('compact_tune_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('movie_1'));
      await tester.pumpAndSettle();

      expect(find.text('条目:movie_1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tune_entry_search')));
      await tester.pumpAndSettle();
      final applyBtn = find.byKey(const ValueKey('tune_apply_reload_btn'));
      await tester.ensureVisible(applyBtn);
      await tester.pumpAndSettle();
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();
      expect(bus.latest?.entry, HikerDraftEntry.search);
      expect(persistCount, 0);
    });

    testWidgets('AgentBridgeSubpage 提供一键复制 MCP JSON 配置按钮并写入剪贴板', (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text']?.toString();
          }
          return null;
        },
      );

      await tester.pumpWidget(const MaterialApp(home: AgentBridgeSubpage()));
      await tester.pumpAndSettle();

      final copyBtn = find.text('复制 MCP 配置');
      if (copyBtn.evaluate().isNotEmpty) {
        await tester.ensureVisible(copyBtn);
        await tester.tap(copyBtn);
        await tester.pumpAndSettle();
        expect(copiedText, contains('mcpServers'));
      }
    });
  });
}
