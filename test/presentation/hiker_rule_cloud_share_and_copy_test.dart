import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';

void main() {
  test('1. CloudShareDriveService.extractRulePayloadJson 支持提取标准海阔规则 JSON', () {
    final hikerRule = HikerRule(
      id: 'hiker-bookmark-ui',
      title: '书签UI',
      author: '官方内置',
      group: '工具',
      version: '727',
      url: 'hiker://empty',
      colType: 'text_1',
      findRule: 'js:setResult([]);',
    );

    final raw = CloudShareDriveService.extractRulePayloadJson(hikerRule);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['title'], '书签UI');
    expect(decoded['find_rule'], 'js:setResult([]);');
    expect(decoded['group'], '工具');
  });

  testWidgets('2. RuleSingleShareSheet 对海阔规则放开云空间分享与管理，且所有文案精简直观', (tester) async {
    final hikerRule = HikerRule(
      id: 'hiker-bookmark-ui',
      title: '书签UI',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => RuleSingleShareSheet.show(
                  context: ctx,
                  rule: hikerRule,
                  onCopyCloudShortCommand: () {},
                ),
                child: const Text('打开分享'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开分享'));
    await tester.pumpAndSettle();

    expect(find.text('分享与导出「书签UI」'), findsOneWidget);
    expect(find.text('支持海阔视界与 DeepCloud 跨端互导'), findsOneWidget);
    expect(find.text('上传至规则云空间 (dccloud://)'), findsOneWidget);
    expect(find.text('生成云端短码，支持密码、有效期与覆盖更新'), findsOneWidget);
    expect(find.text('管理我的规则云空间'), findsOneWidget);
    expect(find.text('查看分享码、改密码或替换/删除规则'), findsOneWidget);
    expect(find.text('复制云剪贴板短口令'), findsOneWidget);
    expect(find.text('复制离线完整口令'), findsOneWidget);
    expect(find.text('导出 .hkzip 压缩包'), findsOneWidget);
    expect(find.text('提交到规则仓库'), findsOneWidget);
  });
}
