import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/market/import/rule_click_import_handler.dart';
import 'package:deepcloud_mobile/core/router/action_navigation_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_content_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_scripts.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    await AppDatabase.instance.database;
  });

  const sampleShareText =
      '海阔视界规则分享，当前分享的是：小程序【测试影视源】￥home_rule￥{"title":"测试影视源","url":"https://example.com"}';
  final base64RuleUri = 'rule://${base64Encode(utf8.encode(sampleShareText))}';

  test('RuleClickImportHandler 精准解码 Base64 rule:// 与 hiker://import 并保留纯规则切换语义', () {
    expect(RuleClickImportHandler.extractImportPayload(base64RuleUri), sampleShareText);
    expect(
      RuleClickImportHandler.extractImportPayload('hiker://import?url=${Uri.encodeComponent('https://example.com/rule.json')}'),
      'https://example.com/rule.json',
    );
    expect(RuleClickImportHandler.extractImportPayload('rule://豆瓣'), isNull);
    expect(RuleClickImportHandler.extractImportPayload('rule://豆瓣@电影'), isNull);
  });

  test('HikerActionParser 与 ActionNavigationParser 均将 Base64 rule:// 解包为可导入 ruleToken', () {
    final nav1 = HikerActionParser.parseNavigation(base64RuleUri);
    expect(nav1.kind, HikerNavKind.ruleToken);
    expect(nav1.token, sampleShareText);

    final nav2 = ActionNavigationParser.parseNavigation(base64RuleUri);
    expect(nav2.kind, HikerNavKind.ruleToken);
    expect(nav2.token, sampleShareText);

    final switchNav = HikerActionParser.parseNavigation('rule://豆瓣@电影');
    expect(switchNav.kind, HikerNavKind.rule);
    expect(switchNav.ruleTitle, '豆瓣');
    expect(switchNav.filterValue, '电影');
  });

  test('EmbeddedWebviewScripts 暴露 importRule 桥接且 WebView 拦截导入跳转', () {
    expect(EmbeddedWebviewScripts.bridgeAndSniffHook, contains('bridge.importRule'));
    expect(EmbeddedWebviewScripts.bridgeAndSniffHook, contains('hikerBridgeImportRule'));
    expect(EmbeddedWebviewScripts.bridgeAndSniffHook, contains('__dcRuleLinkImportHook'));

    final hikerImportUrl =
        'hiker://import?rule=${Uri.encodeComponent(sampleShareText)}';
    String? capturedCmd;
    final policy = EmbeddedWebviewContentResolver.handleOverrideUrlLoading(
      WebUri(hikerImportUrl),
      currentUrl: 'https://example.com/guide',
      onRuleImportRequested: (cmd) => capturedCmd = cmd,
    );
    expect(policy, NavigationActionPolicy.CANCEL);
    expect(capturedCmd, isNotNull);
    expect(RuleClickImportHandler.extractImportPayload(capturedCmd!), sampleShareText);
  });

  testWidgets('原生按钮点击 rule://<Base64> 弹出「导入小程序规则」确认框并可确认入库', (tester) async {
    final hostRule = HikerRule(id: 'host_1', title: '规则发布页', url: 'https://example.com');
    final importButton = RuleItem(
      title: '⬇ 导入到海阔',
      url: base64RuleUri,
      colType: ArticleColType.textCenter1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => HikerActionDispatcher.dispatchClick(
                context: ctx,
                item: importButton,
                rule: hostRule,
                onVarChanged: (_, __) {},
                onRefresh: () {},
                onPlayVideo: (_, __) {},
              ),
              child: const Text('触发点击'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('触发点击'));
    await tester.pumpAndSettle();

    expect(find.text('导入小程序规则'), findsOneWidget);
    expect(find.textContaining('测试影视源'), findsOneWidget);
    expect(find.text('确认导入'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('导入小程序规则'), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });
}
