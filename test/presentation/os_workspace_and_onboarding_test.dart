import 'package:deepcloud_mobile/presentation/pages/home/home_empty_onboarding_canvas.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('HomeEmptyOnboardingCanvas renders whitebox CTA without temp workspace button', (tester) async {
    var importTapped = false;
    var marketTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildDarkTheme(),
        home: Scaffold(
          body: HomeEmptyOnboardingCanvas(
            onOpenImport: () => importTapped = true,
            onOpenMarket: () => marketTapped = true,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('暂无已安装规则'), findsOneWidget);
    expect(find.byKey(const ValueKey('empty_workspace_btn')), findsNothing);
    await tester.tap(find.text('导入规则'));
    await tester.tap(find.text('规则市场'));
    expect(importTapped, isTrue);
    expect(marketTapped, isTrue);
  });
}
