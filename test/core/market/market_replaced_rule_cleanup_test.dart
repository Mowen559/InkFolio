import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/market/market_replaced_rule_cleanup.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final db = await AppDatabase.instance.database;
    await db.delete('hk_rules');
    await db.delete('hk_storage');
  });

  test('defaults to prompt policy and persists user choice', () async {
    expect(await MarketReplacedRuleCleanup.loadPolicy(), ReplacedRuleCleanupPolicy.prompt);
    await MarketReplacedRuleCleanup.savePolicy(ReplacedRuleCleanupPolicy.auto);
    expect(await MarketReplacedRuleCleanup.loadPolicy(), ReplacedRuleCleanupPolicy.auto);
    await MarketReplacedRuleCleanup.savePolicy(ReplacedRuleCleanupPolicy.keep);
    expect(await MarketReplacedRuleCleanup.loadPolicy(), ReplacedRuleCleanupPolicy.keep);
  });

  test('MarketRuleItem parses replaces and removeReplaced from index JSON', () {
    final item = MarketRuleItem.fromJson({
      'id': 'tool:toolkit-core-runtime',
      'title': '核心运行底座',
      'category': 'capability',
      'replaces': ['toolkit-netdisk-accounts', 'toolkit-tvbox-live-hub'],
      'removeReplaced': true,
    });
    expect(item.replaces, ['toolkit-netdisk-accounts', 'toolkit-tvbox-live-hub']);
    expect(item.removeReplaced, isTrue);
  });

  test('cleanup removes old rule definitions, migrates activeRuleId, and preserves user data', () async {
    final oldNetdisk = HikerRule(
      id: 'deepapp_toolkit-netdisk-accounts',
      title: '网盘服务',
      url: 'deepapp://toolkit-netdisk-accounts',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'toolkit-netdisk-accounts', 'name': '网盘服务', 'version': 3},
        'pages': {'home': {'title': 'home', 'root': {'id': 'r', 'type': 'Page'}}},
      }),
    );
    final newCore = HikerRule(
      id: 'tool:toolkit-core-runtime',
      title: '核心运行底座',
      url: 'deepapp://toolkit-core-runtime',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'replaces': {'toolkit-netdisk-accounts': {'pipelinePrefix': 'nd_acc_', 'pagePrefix': 'nd_acc_'}},
        'app': {'id': 'toolkit-core-runtime', 'name': '核心运行底座', 'version': 1},
        'pages': {'home': {'title': 'home', 'root': {'id': 'r', 'type': 'Page'}}},
      }),
    );

    await AppDatabase.instance.insertOrUpdateRule(oldNetdisk);
    await AppDatabase.instance.insertOrUpdateRule(newCore);
    await AppDatabase.instance.setActiveRuleId(oldNetdisk.id);
    await AppDatabase.instance.putVar('dsl_toolkit_resources_v1', '[{"id":"my-source"}]');
    await AppDatabase.instance.putVar(
      'sys_deep_dsl_apps_v1',
      jsonEncode([jsonDecode(oldNetdisk.sourceJson!), jsonDecode(newCore.sourceJson!)]),
    );
    await AppDatabase.instance.putVar(
      'market_installed_hashes_v1',
      jsonEncode({'tool:toolkit-netdisk-accounts': 'oldhash', 'tool:toolkit-core-runtime': 'newhash'}),
    );

    final replacedIds = MarketReplacedRuleCleanup.extractReplacedIds(rule: newCore);
    final candidates = await MarketReplacedRuleCleanup.findInstalledReplacedRules(
      replacedIds,
      excludeRuleId: newCore.id,
      excludeAppId: 'toolkit-core-runtime',
    );
    expect(candidates.length, 1);
    expect(candidates.first.rule.id, oldNetdisk.id);

    final removed = await MarketReplacedRuleCleanup.cleanupReplacedRules(
      candidates,
      replacementRuleId: newCore.id,
    );
    expect(removed, 1);

    // 新规则保留、旧规则已移除、activeRuleId 已平滑迁移
    final remainingRules = await AppDatabase.instance.getAllRules();
    expect(remainingRules.map((r) => r.id).toList(), [newCore.id]);
    expect(await AppDatabase.instance.getActiveRuleId(), newCore.id);

    // 用户订阅源数据未被误删
    expect(await AppDatabase.instance.getVar('dsl_toolkit_resources_v1'), '[{"id":"my-source"}]');

    // sys_deep_dsl_apps_v1 与 hash 仅移除旧条目
    final apps = jsonDecode((await AppDatabase.instance.getVar('sys_deep_dsl_apps_v1'))!) as List;
    expect(apps.length, 1);
    final hashes = jsonDecode((await AppDatabase.instance.getVar('market_installed_hashes_v1'))!) as Map;
    expect(hashes.containsKey('tool:toolkit-netdisk-accounts'), isFalse);
    expect(hashes['tool:toolkit-core-runtime'], 'newhash');
  });

  testWidgets('prompt dialog lets user confirm and switch to auto policy', (tester) async {
    final oldRule = HikerRule(
      id: 'tool:old-pkg',
      title: '旧版测试底座',
      url: 'deepapp://old-pkg',
      type: 'deep_app',
    );
    ({bool confirmed, bool alwaysAuto})? dialogResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await MarketReplacedRuleCleanup.showConfirmDialogForTest(
                  context,
                  newRuleTitle: '新版统一底座',
                  candidates: [
                    ReplacedRuleCandidate(rule: oldRule, appId: 'old-pkg', replacedKey: 'old-pkg'),
                  ],
                );
              },
              child: const Text('trigger'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    expect(find.text('清理已被替代的旧规则？'), findsOneWidget);
    expect(find.textContaining('旧版测试底座'), findsOneWidget);

    await tester.tap(find.text('以后自动清理已被替代的旧规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除旧规则'));
    await tester.pumpAndSettle();

    expect(dialogResult, (confirmed: true, alwaysAuto: true));
  });
}
