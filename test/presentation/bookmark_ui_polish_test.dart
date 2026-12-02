import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/interactive_input_widget.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/scroll_button_bar.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/text_layout_tile.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';

void main() {
  setUp(() {
    ScrollButtonBar.clearExpandedMemoryForTest();
  });

  tearDown(() {
    ScrollButtonBar.clearExpandedMemoryForTest();
  });

  testWidgets('1. ScrollButtonBar 在可展开横滑模式下启用右缘 ShaderMask 渐隐并跨重建记忆展开态', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pills = List<RuleItem>.generate(
      8,
      (i) => RuleItem(title: '按钮${i + 1}', url: 'https://example.com/$i', colType: ArticleColType.scrollButton),
    );

    Widget buildTree() => MaterialApp(
          home: Scaffold(
            body: ScrollButtonBar(group: pills, onItemTap: (_) {}),
          ),
        );

    await tester.pumpWidget(buildTree());
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(find.text('全部(8)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('scroll-button-expand-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);

    // 卸载后重新挂载同组按钮，应记忆并维持展开状态
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
    await tester.pumpWidget(buildTree());
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets('2. HikerRichText 与 TextLayoutTile 自动合并桌面符号/Emoji 字体回退，消除方块缺字', (tester) async {
    final item = RuleItem(
      title: '📌☆书签🅤🅘☆书签收藏★未收藏',
      desc: '★凡人修仙传',
      url: 'https://example.com',
      colType: ArticleColType.text1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextLayoutTile.buildTextItem(ctx, item, () {}),
          ),
        ),
      ),
    );

    final richWidget = tester.widget<Text>(find.descendant(of: find.byType(HikerRichText), matching: find.byType(Text)));
    expect(richWidget.style?.fontFamilyFallback, containsAll(['Segoe UI Symbol', 'Segoe UI Emoji', 'Microsoft YaHei']));

    final descWidget = tester.widget<Text>(find.text('★凡人修仙传'));
    expect(descWidget.style?.fontFamilyFallback, containsAll(['Segoe UI Symbol', 'Segoe UI Emoji']));
  });

  test('3. HikerX5BridgeScript.onLoadStopSetupScript 包含懒加载海报唤醒与滚动事件派发', () {
    final script = HikerX5BridgeScript.onLoadStopSetupScript(true);
    expect(script, contains('data-original'));
    expect(script, contains('data-src'));
    expect(script, contains('overflow: hidden !important;'));
    expect(script, contains("window.dispatchEvent(new Event('scroll'))"));
  });

  testWidgets('4. 头部 InteractiveInputWidget 与 ScrollButtonBar 采用紧凑纵向尺寸，释放下方视口高度', (tester) async {
    final inputItem = RuleItem(title: '磁力云播', desc: '自动读取磁力链接', url: 'https://example.com', colType: ArticleColType.input);
    final pills = List<RuleItem>.generate(
      4,
      (i) => RuleItem(title: '功能$i', url: 'https://example.com/$i', colType: ArticleColType.scrollButton),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InteractiveInputWidget(item: inputItem, onSubmit: (_) {}),
              ScrollButtonBar(group: pills, onItemTap: (_) {}),
            ],
          ),
        ),
      ),
    );

    final inputHeight = tester.getSize(find.byType(InteractiveInputWidget)).height;
    final barHeight = tester.getSize(find.byType(ScrollButtonBar)).height;
    expect(inputHeight, lessThanOrEqualTo(52.0));
    expect(barHeight, lessThanOrEqualTo(46.0));
  });
}
