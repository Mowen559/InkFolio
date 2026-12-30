import 'package:deepcloud_mobile/core/agent/host_capability_catalog.dart';
import 'package:deepcloud_mobile/core/agent/mcp_prompt_catalog.dart';
import 'package:deepcloud_mobile/core/agent/mcp_rule_dev_resources.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_dev_examples.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_dev_guide.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_dev_examples.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_validator.dart';
import 'package:deepcloud_mobile/core/rules/manual/developer_manual_dsl_sections.dart';
import 'package:deepcloud_mobile/core/rules/manual/developer_manual_hiker_sections.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all neutral Hiker examples pass HikerRuleValidator', () {
    for (final entry in {
      'minimalHtmlRule': HikerRuleDevExamples.minimalHtmlRule,
      'minimalJsonApiRule': HikerRuleDevExamples.minimalJsonApiRule,
    }.entries) {
      final res = HikerRuleValidator.validateMap(entry.value);
      expect(res.valid, isTrue, reason: '${entry.key} failed: ${res.errors}');
    }
  });

  test('all neutral unified DSL examples pass DeepAppRuleValidator', () {
    for (final entry in {
      'minimalHtmlPortalApp': DeepAppDevExamples.minimalHtmlPortalApp,
      'minimalTemplateApp': DeepAppDevExamples.minimalTemplateApp,
      'minimalV2ContractApp': DeepAppDevExamples.minimalV2ContractApp,
      'unifiedDeepAppExample': DeepAppDevExamples.unifiedDeepAppExample,
    }.entries) {
      final res = DeepAppRuleValidator.validatePackageMap(entry.value);
      expect(res.valid, isTrue, reason: '${entry.key} failed: ${res.errors}');
    }
  });

  test('declarative transform docs match v3-style-validator contract', () {
    const ops = DeepAppDevExamples.pipelineOperatorGuide;
    expect(ops['filter'].toString(), contains('cmp'));
    expect(ops['filter'].toString(), contains('value'));
    expect(ops['slice'].toString(), contains('limit'));
    expect(ops['slice'].toString(), isNot(contains('start:')));
    expect(ops['merge'].toString(), contains('mode'));
    expect(ops['merge'].toString(), contains('inputs'));
    expect(ops['merge'].toString(), isNot(contains('sources:')));
    expect(ops['dedup'].toString(), contains('keep'));

    final prim = HostCapabilityCatalog.dslPrimitives
        .firstWhere((e) => e['id'] == 'prim_declarative_transforms');
    expect(prim['snippet'], contains('"cmp":"eq"'));
    final webCmd = HostCapabilityCatalog.dslPrimitives
        .firstWhere((e) => e['id'] == 'prim_web_embed_cmd');
    expect(webCmd['summary'], contains('loadUrl'));
    expect(webCmd['summary'], contains('setTabMuted'));
  });

  test('DeepAppDevGuide syncs missing schema.js components, roots, commands and slots', () {
    expect(
      DeepAppDevGuide.allBuiltinComponents,
      containsAll([
        'BottomSheet',
        'PosterMarquee',
        'FacetFilterSheet',
        'SeasonEpisodePicker',
        'Radio',
        'Checkbox',
        'Textarea',
        'InputNumber',
        'Rate',
        'Alert',
        'Empty',
        'Skeleton',
        'Avatar',
        'Breadcrumb',
        'Divider',
        'Collapse',
        'Steps',
        'ThemeSandbox',
        'OssShowcase',
        'DatePicker',
        'Tooltip',
        'Popover',
        'Dialog',
        'VideoSurface',
        'AudioSurface',
        'WebSurface',
      ]),
    );
    expect(DeepAppDevGuide.expressionRoots, containsAll(['vars', 'room', 'computed']));
    expect(DeepAppDevGuide.pipelineOperators, containsAll(['regexExtract', 'branch', 'tryCatch', 'forEach', 'mapSteps']));
    expect(DeepAppDevGuide.actionTypes, containsAll(['slotEmit', 'slotInvoke']));
    expect(DeepAppDevGuide.allBuiltinComponents, contains('ExtensionSlot'));
    expect(DeepAppDevGuide.webCommands, hasLength(11));
    expect(DeepAppDevGuide.webEmbedEvents, hasLength(8));
    expect(DeepAppDevGuide.contributionSlots, hasLength(8));
    expect(DeepAppDevGuide.contributionSlots, contains('player.background'));
    expect(DeepAppDevGuide.hostMountableSlots, hasLength(22));
    expect(DeepAppDevGuide.ecosystemRoles, contains('browser-provider'));
  });

  test('manual sections contain only neutral placeholder URLs and sync with MCP resources', () {
    final allSections = [
      ...DeveloperManualDslSections.overviewSections,
      ...DeveloperManualHikerSections.sections,
      ...DeveloperManualDslSections.dslSections,
    ];
    final urlRe = RegExp(r'https?://[^\s"\x27`\],;)]+');
    for (final s in allSections) {
      final blob = [
        s.summary,
        s.callout ?? '',
        ...s.bullets,
        ...s.rows.expand((r) => [r.detail, r.example ?? '']),
        ...s.codeBlocks.map((c) => c.code),
      ].join('\n');
      for (final m in urlRe.allMatches(blob)) {
        final u = m.group(0)!;
        expect(
          u.startsWith('https://example.invalid'),
          isTrue,
          reason: 'Section ${s.id} contains non-neutral URL: $u',
        );
      }
    }

    final md = McpRuleDevResources.readMarkdown(McpRuleDevResources.deepAppQuickstartUri);
    expect(md, isNotNull);
    expect(md, contains('example.unified.app'));
    expect(md, contains('slotInvoke'));
    expect(md, contains('webCommand'));
    expect(md, contains('oss_widgets'));
    expect(md, contains('mohai-web-bridge'));
    expect(md, contains('冻结'));
    expect(md, contains('browser-provider'));
    expect(md, contains('player.background'));
    expect(md, contains('onSnapshot'));
    expect(md, contains('capabilityBase'));

    expect(McpPromptCatalog.serverInstructions, contains('oss_widgets'));
    expect(McpPromptCatalog.serverInstructions, contains('mohai-web-bridge'));
    expect(McpPromptCatalog.serverInstructions, contains('冻结'));
    expect(McpPromptCatalog.serverInstructions, contains('player.background'));
    expect(McpPromptCatalog.serverInstructions, contains('browser-provider'));

    final threeTrack = DeveloperManualDslSections.overviewSections
        .firstWhere((s) => s.id == 'ov_three_track_ui');
    expect(threeTrack.rows, hasLength(3));
    final capSlots = DeveloperManualDslSections.overviewSections
        .firstWhere((s) => s.id == 'ov_capability_and_slots');
    expect(capSlots.rows, hasLength(6));
  });
}
