import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/config/rule_override_helpers.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/rule_search_input_manager_page.dart';

void main() {
  setUp(() async {
    AppSettings.debugVarWriterOverride = (_, __) async {};
    await AppSettings.instance.setHideRuleSearchInput(true);
    await AppSettings.instance.setRuleHideSearchOverridesBatch({
      '皮卡丘音乐站': null,
      '普通规则A': null,
    });
  });

  tearDown(() {
    AppSettings.debugVarWriterOverride = null;
  });

  test('RuleOverrideHelpers decodes and resolves tri-state overrides', () {
    final decoded = RuleOverrideHelpers.decode('{"皮卡丘音乐站": false, "规则B": "1"}');
    expect(decoded['皮卡丘音乐站'], isFalse);
    expect(decoded['规则B'], isTrue);
    expect(RuleOverrideHelpers.resolve(decoded, true, '皮卡丘音乐站'), isFalse);
    expect(RuleOverrideHelpers.resolve(decoded, true, '未配置规则'), isTrue);
  });

  test('AppSettings per-rule hide search input override takes precedence', () async {
    final settings = AppSettings.instance;
    expect(settings.isHideRuleSearchInputForRule('皮卡丘音乐站'), isTrue);

    await settings.setRuleHideSearchOverride('皮卡丘音乐站', false);
    expect(settings.isHideRuleSearchInputForRule('皮卡丘音乐站'), isFalse);
    expect(settings.isHideRuleSearchInputForRule('普通规则A'), isTrue);

    await settings.setRuleHideSearchOverride('皮卡丘音乐站', null);
    expect(settings.isHideRuleSearchInputForRule('皮卡丘音乐站'), isTrue);
  });

  testWidgets('RuleSearchInputManagerPage toggles per-rule search input visibility', (tester) async {
    final rules = [
      HikerRule(id: 'r1', title: '皮卡丘音乐站', group: 'B 音乐', url: 'https://example.com'),
      HikerRule(id: 'r2', title: '普通规则A', group: '影视', url: 'https://example.com'),
    ];

    await tester.pumpWidget(
      MaterialApp(home: RuleSearchInputManagerPage(initialRules: rules)),
    );
    await tester.pumpAndSettle();

    expect(find.text('皮卡丘音乐站'), findsOneWidget);
    expect(find.text('当前：跟随全局（隐藏自带搜索框）'), findsNWidgets(2));

    final ruleSwitch = find.byType(Switch).at(1);
    await tester.tap(ruleSwitch);
    await tester.pumpAndSettle();

    expect(AppSettings.instance.isHideRuleSearchInputForRule('皮卡丘音乐站'), isFalse);
    expect(find.text('已单独设为：保留自带搜索框'), findsOneWidget);
    expect(find.text('恢复跟随'), findsOneWidget);
  });
}
