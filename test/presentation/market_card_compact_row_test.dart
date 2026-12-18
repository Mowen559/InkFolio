import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_rule_card.dart';

void main() {
  testWidgets('规则仓库窄屏卡片将历史版本与导入状态按钮排布在同一行且无溢出', (tester) async {
    final item = MarketRuleItem.fromJson({
      'id': 'tool:toolkit-netdisk-account',
      'title': '网盘服务',
      'author': 'DeepCloud Community',
      'version': '3',
      'category': 'capability',
      'capabilityBase': true,
      'roles': ['netdisk-provider', 'stream-resolver'],
      'description': '提供网盘扫码登录网页登录能力',
      'ruleUrl': 'https://example.com/v3.json',
      'versions': [
        {'version': '3', 'ruleUrl': 'https://example.com/v3.json'},
        {'version': '2', 'ruleUrl': 'https://example.com/v2.json'},
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 220, // 模拟手机端侧边栏规则仓库窄列宽度
              child: ListView(
                children: [
                  MarketRuleCard(
                    item: item,
                    isInstalled: true,
                    hasUpdate: false,
                  ),
                  const SizedBox(height: 10),
                  MarketRuleCard(
                    item: item,
                    isInstalled: false,
                    hasUpdate: false,
                  ),
                  const SizedBox(height: 10),
                  MarketRuleCard(
                    item: item,
                    isInstalled: true,
                    hasUpdate: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final histories = find.text('历史版本 (2)');
    expect(histories, findsNWidgets(3));

    final yHist0 = tester.getCenter(histories.at(0)).dy;
    final yImported = tester.getCenter(find.text('已导入')).dy;
    expect((yHist0 - yImported).abs(), lessThan(2.0));

    final yHist1 = tester.getCenter(histories.at(1)).dy;
    final yImportBtn = tester.getCenter(find.text('一键导入')).dy;
    expect((yHist1 - yImportBtn).abs(), lessThan(2.0));

    final yHist2 = tester.getCenter(histories.at(2)).dy;
    final yUpdateBtn = tester.getCenter(find.text('更新')).dy;
    expect((yHist2 - yUpdateBtn).abs(), lessThan(2.0));
  });
}
