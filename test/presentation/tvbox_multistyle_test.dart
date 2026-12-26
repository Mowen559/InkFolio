import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_style_helper.dart';
import 'package:deepcloud_mobile/presentation/dsl/tvbox_filter_breadcrumb_and_pref_bar.dart';
import 'package:deepcloud_mobile/presentation/dsl/tvbox_multistyle_section.dart';

void main() {
  test('TvboxStyleHelper 四级继承、钳制、分段、分页与目录守卫', () {
    final spec = TvboxStyleHelper.resolveTvboxStyle(
      siteStyle: {'type': 'list', 'ratio': 1.2},
      classStyle: {'type': 'rect', 'ratio': 5.0},
      vodStyle: {'type': 'full'},
    );
    expect(spec.type, TvboxStyleType.full);
    expect(spec.ratio, 2.5);

    final override = TvboxStyleHelper.resolveTvboxStyle(
      userPref: const TvboxStylePref(mode: TvboxPrefMode.text),
      vodStyle: {'type': 'full'},
    );
    expect(override.type, TvboxStyleType.text);

    final segs = TvboxStyleHelper.segmentItemsByStyle<Map<String, dynamic>>(
      [
        {'id': '1', 'style': {'type': 'full'}},
        {'id': '2', 'style': {'type': 'rect', 'ratio': 0.75}},
        {'id': '3', 'style': {'type': 'rect', 'ratio': 0.75}},
        {'id': '4', 'style': {'type': 'text'}},
      ],
      (it, _) => TvboxStyleHelper.resolveTvboxStyle(vodStyle: it['style']),
    );
    expect(segs.length, 3);
    expect(segs[1].items.length, 2);

    expect(
      TvboxStyleHelper.evaluatePagination({'page': '2', 'pagecount': '999'}, [{'id': 'a'}], prevIds: {'a'}).hasMore,
      isFalse,
    );
    expect(TvboxStyleHelper.canPushFolder(const [TvboxFolderFrame(id: 'd1', title: '目录1')], 'd1').$1, isFalse);
    expect(TvboxStyleHelper.prefKey('tv', sourceId: 's1'), 'tvbox_style_pref:tv:s1');
  });

  testWidgets('TvboxMultistyleSection 五态分段与窄屏筛选面包屑无溢出', (tester) async {
    Map<String, dynamic>? tapped;
    int? poppedTo;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  TvboxFilterBreadcrumbAndPrefBar(
                    filterGroups: const [
                      {'id': 'year', 'title': '年份', 'options': [{'id': '2026', 'label': '2026'}]},
                    ],
                    onApplyFilters: (_) {},
                    folderStack: const [TvboxFolderFrame(id: 'f1', title: '科幻专题')],
                    onPopToDepth: (d) => poppedTo = d,
                    pref: const TvboxStylePref(),
                    onPrefChanged: (_) {},
                    onResetPref: () {},
                  ),
                  const SizedBox(height: 12),
                  TvboxMultistyleSection(
                    items: const [
                      {'id': '1', 'title': '横幅条目', 'style': {'type': 'full'}},
                      {'id': '2', 'title': '列表条目', 'vodTag': 'folder', 'style': {'type': 'list'}, 'year': '2026'},
                      {'id': '3', 'title': '纯文本目录', 'style': {'type': 'text'}},
                      {'id': '4', 'title': '阿凡达', 'style': {'type': 'oval'}},
                      {'id': '5', 'title': '海报条目', 'badge': '4K', 'style': {'type': 'rect', 'ratio': 0.75}},
                    ],
                    onItemTap: (it, _) => tapped = it,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('科幻专题'), findsOneWidget);
    expect(find.text('布局偏好'), findsOneWidget);

    await tester.tap(find.text('根目录'));
    await tester.pump();
    expect(poppedTo, 0);

    await tester.tap(find.text('纯文本目录'));
    await tester.pump();
    expect(tapped?['id'], '3');
  });
}
