import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/presentation/toolkits/grouped_source_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('GroupedSourceListView 默认折叠订阅资源包，点击展开且搜索自动展开', (tester) async {
    const packA = DslResourcePack(id: 'pack_a', title: '测试包A', kind: 'tvbox_pack', subscriptionUrl: 'https://a.example/sub');
    const packB = DslResourcePack(id: 'pack_b', title: '测试包B', kind: 'tvbox_pack');
    final entries = <ToolkitResourceEntry>[
      const ToolkitResourceEntry(id: 'loose_1', kind: 'tvbox_py', domain: 'video', title: '独立夸克源'),
      for (var i = 1; i <= 5; i++)
        ToolkitResourceEntry(id: 'a_$i', kind: 'tvbox_cat', domain: 'video', packId: 'pack_a', title: '包A站点$i'),
      for (var i = 1; i <= 5; i++)
        ToolkitResourceEntry(id: 'b_$i', kind: 'tvbox_cms', domain: 'video', packId: 'pack_b', title: '包B站点$i'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupedSourceListView(
              entries: entries,
              packs: const [packA, packB],
              onChanged: () async {},
              rowBuilder: (list, i) => Text(list[i].title, key: ValueKey('row_${list[i].id}')),
            ),
          ),
        ),
      ),
    );

    // 默认折叠：包头与独立源可见，组内成员隐藏
    expect(find.text('测试包A'), findsOneWidget);
    expect(find.text('测试包B'), findsOneWidget);
    expect(find.text('5/5 启用'), findsNWidgets(2));
    expect(find.text('独立夸克源'), findsOneWidget);
    expect(find.byKey(const ValueKey('row_a_1')), findsNothing);
    expect(find.byKey(const ValueKey('row_b_1')), findsNothing);

    // 点击包A组头展开
    await tester.tap(find.byKey(const ValueKey('source_pack_header_pack_a')));
    await tester.pump();
    expect(find.byKey(const ValueKey('row_a_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('row_b_1')), findsNothing);

    // 搜索关键词自动展开匹配包B
    await tester.enterText(find.byType(TextField), '包B站点3');
    await tester.pump();
    expect(find.byKey(const ValueKey('row_b_3')), findsOneWidget);
    expect(find.byKey(const ValueKey('row_a_1')), findsNothing);
    expect(find.byKey(const ValueKey('row_loose_1')), findsNothing);
  });
}
