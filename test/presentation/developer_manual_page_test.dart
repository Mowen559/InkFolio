import 'package:deepcloud_mobile/core/rules/manual/developer_manual_models.dart';
import 'package:deepcloud_mobile/presentation/components/guide/developer_manual_entry_card.dart';
import 'package:deepcloud_mobile/presentation/components/guide/developer_manual_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DeveloperManualEntryCard opens DeveloperManualPage on selected tab', (tester) async {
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

    expect(find.text('开发者手册（海阔规则 · DSL v1/v2/v3）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tutorial_open_dev_manual_btn')));
    await tester.pumpAndSettle();

    expect(find.byType(DeveloperManualPage), findsOneWidget);
    expect(find.text('一、双引擎选型与零内置代码红线'), findsOneWidget);
  });

  testWidgets('DeveloperManualPage switches all 6 tabs and filters sections by search', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DeveloperManualPage(initialTab: ManualTabId.overview),
      ),
    );

    for (final tab in ManualTabId.values) {
      expect(find.byKey(ValueKey('dev_manual_tab_${tab.name}')), findsOneWidget);
    }

    expect(find.text('二、DSL v1 / v2 / v3 核心能力对比矩阵'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('dev_manual_search_input')),
      'objectMerge',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('dev_manual_tab_dslV3')));
    await tester.pumpAndSettle();
    expect(find.text('二、零 JS 纯声明式数据变换六算子（真契约）'), findsOneWidget);
    expect(find.text('一、DSL v3 专属自由编排组件与无头原语'), findsNothing);
  });
}
