import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';

void main() {
  testWidgets('验证搜索页全网热榜风向标渲染、榜单切换与点击直搜交互', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SearchPage(enableDatabase: false),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 1. 验证热榜风向标标题与分类存在
    expect(find.text('全网热搜风向标'), findsOneWidget);
    expect(find.text('热播影视榜'), findsOneWidget);
    expect(find.text('高分动漫榜'), findsOneWidget);
    expect(find.text('神作美剧榜'), findsOneWidget);

    // 2. 默认影视榜包含热门项目（例如流浪地球 2、繁花）
    expect(find.text('流浪地球 2'), findsWidgets); // 包含热门发现与排行榜两处
    expect(find.text('繁花'), findsWidgets);

    // 3. 点击切换至高分动漫榜
    await tester.tap(find.text('高分动漫榜'));
    await tester.pumpAndSettle();

    // 验证动漫榜项呈现（如咒术回战 第二季、葬送的芙莉莲）
    expect(find.text('葬送的芙莉莲'), findsOneWidget);
    expect(find.text('咒术回战 第二季'), findsOneWidget);

    // 4. 点击排行榜条目直搜
    await tester.tap(find.text('葬送的芙莉莲'));
    await tester.pump();

    // 输入框内容已填入该影视剧名
    expect(find.widgetWithText(TextField, '葬送的芙莉莲'), findsOneWidget);
  });
}
