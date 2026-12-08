import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_preview.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_editable.dart';
import 'package:deepcloud_mobile/core/rules/hiker_draft_hot_reload_bus.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_generator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_lan_preview_handler.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_draft_preview_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_sandbox_preview_page.dart';

void main() {
  testWidgets('Hiker 宿主完成渲染才回传当前版本ACK，失败不冒充通过', (tester) async {
    final bus = HikerDraftHotReloadBus.forTesting();
    final rule = HikerRule(id: 'preview', title: '中立预览', url: 'hiker://empty', findRule: 'js: setResult([]);');
    final ticket = AuthoringPreview.instance
        .publish(channel: 'hiker', rule: RuleEditable.project(rule), revision: bus.revision + 1);
    bus.publishDraft(rule: rule, authoringRunId: ticket.run.runId);
    final pending = Completer<HikerRuleDraftRunResult>();
    await tester.pumpWidget(MaterialApp(
        home: HikerDraftPreviewPage(
            bus: bus,
            draftRunner: ({required rule, required entry, targetUrl, keyword = '', pagePath, page = 1}) =>
                pending.future)));
    expect(ticket.report['preview']['phase'], 'received');
    expect(ticket.report['stages']['preview']['status'], 'running');
    pending.complete(HikerRuleDraftRunResult(
        success: true,
        entry: HikerDraftEntry.home,
        resolvedUrl: 'hiker://empty',
        durationMs: 1,
        items: [RuleItem(title: '渲染内容')]));
    await tester.pumpAndSettle();
    expect(ticket.report['preview']['phase'], 'rendered');
    expect(ticket.report['preview']['rendererMode'], 'fixture');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(bus.isPreviewPageActive, false);
  });
  testWidgets('Hiker 运行失败触发failedACK', (tester) async {
    final bus = HikerDraftHotReloadBus.forTesting();
    final rule = HikerRule(id: 'failed', title: '失败预览', url: 'hiker://empty', findRule: 'js: setResult([]);');
    final ticket = AuthoringPreview.instance
        .publish(channel: 'hiker', rule: RuleEditable.project(rule), revision: bus.revision + 1);
    bus.publishDraft(rule: rule, authoringRunId: ticket.run.runId);
    await tester.pumpWidget(MaterialApp(
        home: HikerDraftPreviewPage(
            bus: bus,
            draftRunner: ({required rule, required entry, targetUrl, keyword = '', pagePath, page = 1}) async =>
                HikerRuleDraftRunResult(
                    success: false,
                    entry: entry,
                    resolvedUrl: rule.url,
                    durationMs: 1,
                    errorMessage: 'fixture failure'))));
    await tester.pumpAndSettle();
    expect(ticket.report['preview']['phase'], 'failed');
    expect(ticket.report['stages']['preview']['status'], 'failed');
    expect(tester.takeException(), isNull);
  });
  for (final version in ['v1', 'v2']) {
    testWidgets('DeepApp $version 可见宿主首帧回执关联同一版本', (tester) async {
      final raw =
          Map<String, dynamic>.from(DeepAppRuleGenerator.generate(version: version, mode: 'blank')['rule'] as Map);
      final ticket = AuthoringPreview.instance.publish(channel: 'deep_app', rule: raw);
      DslLanPreviewHandler.latestSession.value = DslLanPreviewSession(
          package: DeepAppPackage.fromJson(raw),
          rawPackageJson: raw,
          packageHash: 'neutral',
          senderName: 'fixture',
          receivedAtMs: 1,
          authoringRunId: ticket.run.runId,
          authoringRevision: ticket.revision,
          authoringContentHash: ticket.run.contentHash);
      await tester.pumpWidget(const MaterialApp(home: DslSandboxPreviewPage()));
      await tester.pumpAndSettle();
      expect(ticket.report['preview']['phase'], 'rendered');
      expect(AuthoringRunStore.instance.query(ticket.run.runId)['contentHash'], ticket.run.contentHash);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      DslLanPreviewHandler.latestSession.value = null;
    });
  }
}
