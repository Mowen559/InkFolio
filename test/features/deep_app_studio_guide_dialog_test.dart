import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/deep_app_studio_guide_dialog.dart';

void main() {
  testWidgets('DeepAppStudioGuideDialog renders metadata chips, MCP prompt copy, and core actions', (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final rule = HikerRule(
      id: 'zhenyin_v2',
      title: '枕音',
      url: 'deepapp://zhenyin',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'dslVersion': 'v2',
        'title': '枕音',
        'pages': {'home': {}, 'detail': {}},
        'pipelines': {'fetchHome': {}, 'search': {}, 'resolvePlay': {}},
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepAppStudioGuideDialog(
            rule: rule,
            onOpenShareSheet: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('墨海原生规则：枕音'), findsOneWidget);
    expect(find.text('DSL v2'), findsOneWidget);
    expect(find.text('2 个页面'), findsOneWidget);
    expect(find.text('3 条管道'), findsOneWidget);
    expect(find.textContaining('list_host_capabilities'), findsOneWidget);
    expect(find.text('复制 JSON'), findsOneWidget);
    expect(find.text('分享 / 导出'), findsOneWidget);
    expect(find.text('真机预览'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);

    await tester.tap(find.text('复制 AI 修改指令'));
    await tester.pumpAndSettle();
    expect(copiedText, contains('get_rule(id="zhenyin_v2")'));
    expect(copiedText, contains('patch_rule_draft'));
  });
}
