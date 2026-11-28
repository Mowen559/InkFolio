import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_discovery_loader.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';

void main() {
  Widget buildTestApp({
    String? initialKeyword,
    Future<List<String>> Function(String keyword)? suggestionFetcher,
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(1280, 720)),
        child: SearchPage(
          rule: HikerRule(
            id: 'test-rule',
            title: '测试源',
            url: 'hiker://empty',
            searchUrl: 'hiker://empty',
            searchFind: 'js: setResult([])',
          ),
          initialKeyword: initialKeyword,
          suggestionFetcher: suggestionFetcher,
          initialDiscovery: const SearchDiscoveryBundle(
            providerTitle: '测试发现组件',
            hotTags: ['插件热词Alpha'],
            hotKeywords: ['插件热词Alpha'],
            categories: [],
          ),
          enableDatabase: false,
        ),
      ),
    );
  }

  testWidgets('点击热门发现标签直接搜索时，不请求联想词且不弹出推荐浮层', (tester) async {
    var fetchCount = 0;

    await tester.pumpWidget(buildTestApp(
      suggestionFetcher: (kw) async {
        fetchCount++;
        return ['$kw 免费播放', '$kw 在线观看'];
      },
    ));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('插件热词Alpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(fetchCount, 0);
    expect(find.text('插件热词Alpha 免费播放'), findsNothing);
    expect(find.text('插件热词Alpha 在线观看'), findsNothing);
  });

  testWidgets('手动输入后在途联想请求延迟返回，若已点击搜索则结果不会重新弹出浮层', (tester) async {
    final completer = Completer<List<String>>();

    await tester.pumpWidget(buildTestApp(
      suggestionFetcher: (_) => completer.future,
    ));
    await tester.pump(const Duration(milliseconds: 100));

    // 手动输入触发防抖并等待发出联想请求
    await tester.enterText(find.byType(TextField), '流浪地球 2');
    await tester.pump(const Duration(milliseconds: 220));

    // 在联想请求返回前，用户直接点击「搜索」按钮
    await tester.tap(find.widgetWithText(FilledButton, '搜索'));
    await tester.pump();

    // 模拟搜索进行中或结束后，旧的联想请求才延迟返回
    completer.complete(const [
      '流浪地球2免费播放高清版在线观看',
      '流浪地球2免费观看',
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('流浪地球2免费播放高清版在线观看'), findsNothing);
    expect(find.text('流浪地球2免费观看'), findsNothing);
  });

  testWidgets('手动输入展示联想浮层后，点击联想词或点击外部区域均可关闭浮层', (tester) async {
    await tester.pumpWidget(buildTestApp(
      suggestionFetcher: (kw) async => ['$kw 高清版', '$kw 完整版'],
    ));
    await tester.pump(const Duration(milliseconds: 100));

    // 1. 弹出联想浮层后，点击底部未被遮挡的外部区域收起
    await tester.enterText(find.byType(TextField), '沙丘');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();

    expect(find.text('沙丘 高清版'), findsOneWidget);

    await tester.tapAt(const Offset(400, 500));
    await tester.pump();
    expect(find.text('沙丘 高清版'), findsNothing);

    // 2. 再次编辑弹出联想浮层后，点击联想词搜索并收起
    await tester.enterText(find.byType(TextField), '三体');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();

    expect(find.text('三体 高清版'), findsOneWidget);

    await tester.tap(find.text('三体 高清版'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.byType(ListTile), findsNothing);
    expect(find.text('三体 完整版'), findsNothing);
  });
}
