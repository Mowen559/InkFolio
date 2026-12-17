import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_scripts.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/agent_bridge_subpage.dart';

void main() {
  group('MCP onboarding guide', () {
    test('is available offline and follows the settings setup flow', () {
      final steps = FeatureGuideScripts.stepsForChapter(
        GuideChapter.mcpSetup,
        isOfflineOnly: true,
      );

      expect(GuideChapter.mcpSetup.title, 'MCP 接入');
      expect(steps.map((step) => step.id), [
        'mcp_open_settings',
        'mcp_open_gateway',
        'mcp_local_enable',
        'mcp_lan_optional',
        'mcp_copy_config',
      ]);
      expect(steps.first.anchorId, FeatureGuideAnchors.sidebarNavSettings);
      expect(steps[1].anchorId, FeatureGuideAnchors.settingsAgentMcp);
      expect(steps[2].anchorId, FeatureGuideAnchors.agentMcpEnabled);
      expect(steps[3].anchorId, FeatureGuideAnchors.agentMcpAllowLan);
      expect(steps[3].description, contains('可点「下一步」跳过'));
      expect(steps.last.anchorId, FeatureGuideAnchors.agentMcpCopyConfig);
    });

    test('does not make enabled MCP or LAN switches interactive targets', () {
      final steps = FeatureGuideScripts.stepsForChapter(
        GuideChapter.mcpSetup,
        isOfflineOnly: false,
        mcpEnabled: true,
        allowLan: true,
      );

      expect(steps[2].id, 'mcp_local_enabled');
      expect(steps[2].anchorId, isNull);
      expect(steps[2].allowTargetTap, isFalse);
      expect(steps[3].id, 'mcp_lan_enabled');
      expect(steps[3].anchorId, isNull);
      expect(steps[3].allowTargetTap, isFalse);
      expect(steps.last.fallbackAnchorId, FeatureGuideAnchors.agentMcpEnabled);
    });

    test('enabled local MCP keeps LAN optional without changing its state', () {
      final steps = FeatureGuideScripts.stepsForChapter(
        GuideChapter.mcpSetup,
        isOfflineOnly: true,
        mcpEnabled: true,
        allowLan: false,
      );

      expect(steps[2].id, 'mcp_local_enabled');
      expect(steps[3].id, 'mcp_lan_optional');
      expect(steps[3].anchorId, FeatureGuideAnchors.agentMcpAllowLan);
      expect(steps[3].advanceOnTargetTap, isTrue);
      expect(steps[3].description, contains('只在本机使用可点「下一步」跳过'));
    });

    test(
        'keeps MCP as an optional tutorial chapter outside the default full tour',
        () {
      final fullTour = FeatureGuideScripts.fullTourSteps(isOfflineOnly: true);
      expect(fullTour.any((step) => step.chapter == GuideChapter.mcpSetup),
          isFalse);
    });

    testWidgets('anchors the actual MCP switches and configuration copy action',
        (tester) async {
      final registry = FeatureGuideAnchorRegistry.instance;
      registry.clearForTest();
      await tester.pumpWidget(const MaterialApp(home: AgentBridgeSubpage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(registry.resolveTargetRect(FeatureGuideAnchors.agentMcpEnabled),
          isNotNull);
      expect(registry.resolveTargetRect(FeatureGuideAnchors.agentMcpAllowLan),
          isNotNull);
      expect(registry.resolveTargetRect(FeatureGuideAnchors.agentMcpCopyConfig),
          isNotNull);

      await tester.pumpWidget(const SizedBox.shrink());
      registry.clearForTest();
    });

    testWidgets('copies a local MCP config from the real settings button',
        (tester) async {
      String? copiedText;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(const MaterialApp(home: AgentBridgeSubpage()));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      final copyButton = find.text('复制 MCP 配置');
      await tester.ensureVisible(copyButton);
      await tester.tap(copyButton);
      await tester.pump();

      final config = jsonDecode(copiedText!) as Map<String, dynamic>;
      final server = (config['mcpServers']
          as Map<String, dynamic>)['mohaiyunji'] as Map<String, dynamic>;
      expect(server['url'], startsWith('http://127.0.0.1:'));
      expect(server['url'], endsWith('/mcp'));
      expect(server.containsKey('headers'), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
