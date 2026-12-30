import 'package:deepcloud_mobile/core/rules/manual/developer_manual_models.dart';
import 'package:deepcloud_mobile/presentation/components/guide/developer_manual_entry_card.dart';
import 'package:deepcloud_mobile/presentation/components/guide/developer_manual_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DeveloperManualEntryCard opens DeveloperManualPage on unified overview tab', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: DeveloperManualEntryCard(),
          ),
        ),
      ),
    );

    expect(find.text('开发者手册（海阔规则 · DeepPage DSL）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tutorial_open_dev_manual_btn')));
    await tester.pumpAndSettle();

    expect(find.byType(DeveloperManualPage), findsOneWidget);
    expect(find.text('一、双引擎选型与零内置代码红线'), findsOneWidget);
  });

  testWidgets('DeveloperManualPage shows 4 unified tabs and filters single DeepPage DSL tab by search', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DeveloperManualPage(initialTab: ManualTabId.overview),
      ),
    );

    expect(ManualTabId.values, hasLength(4));
    for (final tab in ManualTabId.values) {
      expect(find.byKey(ValueKey('dev_manual_tab_${tab.name}')), findsOneWidget);
    }

    expect(find.text('二、统一 DeepPage DSL 核心能力全景'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('dev_manual_search_input')),
      'objectMerge',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('dev_manual_tab_dsl')));
    await tester.pumpAndSettle();
    expect(find.text('三、数据提取器、纯声明式六算子与管道控制流'), findsOneWidget);
    expect(find.text('一、统一协议结构、AST 表达式与 35+ 管道'), findsNothing);
  });
}
