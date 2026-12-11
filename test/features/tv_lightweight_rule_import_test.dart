import 'dart:convert';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/market/import/rule_text_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_import_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_import_group_selector.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_manager_more_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TV 端轻量化规则导入与大口令 Isolate 解码回归', () {
    testWidgets('TV 模式打开 RuleImportDialog 仅展示轻量遥控枢纽，无多行 JSON 输入框与下拉阻塞', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => RuleImportDialog.showImportDialog(
                    context: ctx,
                    onReloadRules: () async {},
                  ),
                  child: const Text('打开导入'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开导入'));
      await tester.pumpAndSettle();

      expect(find.text('TV 端轻量导入规则'), findsOneWidget);
      expect(find.text('从规则仓库一键导入'), findsOneWidget);
      expect(find.text('局域网手机 / 电脑推送'), findsOneWidget);
      expect(find.text('从我的规则云空间导入'), findsOneWidget);
      expect(find.text('输入短链接 / 云分享码'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);

      // 点击“输入短链接 / 云分享码”，验证输入大段 JSON 时直接拦截拒绝
      await tester.tap(find.text('输入短链接 / 云分享码'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '{"title":"大JSON规则"}');
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(find.textContaining('不支持直接粘贴大段 JSON'), findsOneWidget);
    });

    testWidgets('TV 模式 RuleImportGroupSelector 使用 TvFocusable 胶囊替代 DropdownButtonFormField', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      String? selected = '影视';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RuleImportGroupSelector(
              availableGroups: const ['影视', '音乐', '工具'],
              recommendation: null,
              selectedGroup: selected,
              allowAutoMode: true,
              onGroupSelected: (g) => selected = g,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.byType(TvFocusable), findsWidgets);
      await tester.tap(find.text('音乐'));
      expect(selected, '音乐');
    });

    testWidgets('TV 模式 RuleManagerMoreSheet 与 RuleSingleShareSheet 裁剪复制云口令与导出功能', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      final sample = HikerRule(
        id: 'tv_test_1',
        title: '测试视频',
        url: 'https://example.com',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => RuleManagerMoreSheet.show(
                      context: ctx,
                      hasRules: true,
                      onEnterBatchMode: () {},
                      onManageGroups: () {},
                      onImportPackageFile: () {},
                      onOpenCloudDrive: () {},
                      onCreateRule: () {},
                      onOpenWidgetHub: () {},
                      onOpenWebIde: () {},
                    ),
                    child: const Text('更多'),
                  ),
                  ElevatedButton(
                    onPressed: () => RuleSingleShareSheet.show(
                      context: ctx,
                      rule: sample,
                      onCopyCloudShortCommand: () {},
                    ),
                    child: const Text('分享'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(find.text('批量管理'), findsOneWidget);
      expect(find.text('我的规则云空间'), findsOneWidget);
      expect(find.text('导入本地压缩包'), findsNothing);
      expect(find.text('网页规则编辑器 (Web IDE)'), findsNothing);
      expect(find.text('新建规则'), findsNothing);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('分享'));
      await tester.pumpAndSettle();
      expect(find.text('复制云剪贴板短口令'), findsNothing);
      expect(find.text('复制离线完整口令'), findsNothing);
      expect(find.text('导出 .hkzip 压缩包'), findsNothing);
      expect(find.text('上传至规则云空间 (dccloud://)'), findsOneWidget);
    });

    test('RuleTextResolver 在后台 Isolate 正常解包超过 64KB 的 Base64 口令', () async {
      final largeScript = 'js:var pad="${'a' * 90000}";setResult([]);';
      final jsonStr = jsonEncode({
        'title': 'TV大体积测试源',
        'author': 'test',
        'version': 2,
        'url': 'https://example.com',
        'find_rule': largeScript,
      });
      final b64 = base64Encode(utf8.encode(jsonStr));
      final token = '海阔视界规则分享，当前分享的是：小程序【TV大体积测试源】￥home_rule_v2￥base64://@TV大体积测试源@$b64';

      final rules = await RuleTextResolver.resolveRulesFromText(token);
      expect(rules, hasLength(1));
      expect(rules.first.title, 'TV大体积测试源');
      expect(rules.first.version, '2');
    });
  });
}
