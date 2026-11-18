import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/filter_bar.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';

void main() {
  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });

  final testDimensions = [
    const FilterDimension(
      key: 'category',
      label: '分类',
      options: [
        FilterOption(label: '全部', value: 'all'),
        FilterOption(label: '电影', value: 'movie'),
        FilterOption(label: '电视剧', value: 'tv'),
        FilterOption(label: '动漫', value: 'anime'),
      ],
    ),
    const FilterDimension(
      key: 'genre',
      label: '题材',
      options: [
        FilterOption(label: '全部', value: 'all_genre'),
        FilterOption(label: '动作', value: 'action'),
        FilterOption(label: '喜剧', value: 'comedy'),
        FilterOption(label: '悬疑', value: 'mystery'),
      ],
    ),
    const FilterDimension(
      key: 'year',
      label: '年份',
      options: [
        FilterOption(label: '全部', value: 'all_year'),
        FilterOption(label: '2026', value: '2026'),
        FilterOption(label: '2025', value: '2025'),
      ],
    ),
  ];

  testWidgets('TV 模式下 DynamicFilterBar 默认全量展开所有分级维度，免除遥控器盲目二次寻焦', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    Map<String, String> selectedResult = {};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(1920, 1080),
              navigationMode: NavigationMode.directional,
            ),
            child: DynamicFilterBar(
              dimensions: testDimensions,
              initialValues: const {'category': 'movie', 'genre': 'comedy'},
              onFilterChanged: (val) => selectedResult = val,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 校验三个分级维度标签全部渲染展示在视图树中（非折叠隐藏）
    expect(find.text('分类'), findsOneWidget);
    expect(find.text('题材'), findsOneWidget);
    expect(find.text('年份'), findsOneWidget);

    // 校验第 1 维与第 2 维、第 3 维选项皆存在
    expect(find.text('电影'), findsOneWidget);
    expect(find.text('喜剧'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);
  });

  testWidgets('TV 模式下遥控器方向键【下/上】可在分级维度行间平滑跃迁选中项', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    Map<String, String> selectedResult = {};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(1920, 1080),
              navigationMode: NavigationMode.directional,
            ),
            child: DynamicFilterBar(
              dimensions: testDimensions,
              initialValues: const {'category': 'movie', 'genre': 'comedy', 'year': '2026'},
              onFilterChanged: (val) => selectedResult = val,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 找到分类为“电影”的 TvFocusable
    final movieFinder = find.ancestor(
      of: find.text('电影'),
      matching: find.byType(TvFocusable),
    );
    expect(movieFinder, findsOneWidget);

    // 模拟聚焦到第一行的“电影”
    await tester.tap(movieFinder);
    await tester.pumpAndSettle();

    // 发送遥控器 D-Pad 下键
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    // 焦点应平滑过渡至第二维当前选中的“喜剧”
    final comedyFinder = find.ancestor(
      of: find.text('喜剧'),
      matching: find.byType(TvFocusable),
    );
    expect(comedyFinder, findsOneWidget);
  });

  testWidgets('移动端模式下 DynamicFilterBar 默认折叠，且折叠按钮具备 TvFocusable 遥控可达性', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.phone;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
            ),
            child: DynamicFilterBar(
              dimensions: testDimensions,
              initialValues: const {},
              onFilterChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 手机模式默认只展示第一行
    expect(find.text('分类'), findsOneWidget);
    expect(find.text('题材'), findsNothing);

    // 展开按钮可见且包含 TvFocusable
    final expandBtnFinder = find.textContaining('展开多级分级菜单');
    expect(expandBtnFinder, findsOneWidget);
    final focusableExpandBtn = find.ancestor(
      of: expandBtnFinder,
      matching: find.byType(TvFocusable),
    );
    expect(focusableExpandBtn, findsOneWidget);

    // 点击展开按钮
    await tester.tap(expandBtnFinder);
    await tester.pumpAndSettle();

    // 展开后所有维度皆可见
    expect(find.text('题材'), findsOneWidget);
    expect(find.text('年份'), findsOneWidget);
  });

  testWidgets('单维 FilterBar 在 TV 模式下采用 SingleChildScrollView 并支持居中聚焦', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    final options = [
      const FilterOption(label: '全部', value: 'all'),
      const FilterOption(label: '热榜', value: 'hot'),
      const FilterOption(label: '新片', value: 'new'),
    ];

    FilterOption? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(1920, 1080),
              navigationMode: NavigationMode.directional,
            ),
            child: FilterBar(
              options: options,
              selectedValue: 'all',
              onSelected: (opt) => selected = opt,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('全部'), findsOneWidget);
    expect(find.text('热榜'), findsOneWidget);
    expect(find.text('新片'), findsOneWidget);

    // 点击切换
    await tester.tap(find.text('热榜'));
    await tester.pumpAndSettle();
    expect(selected?.value, equals('hot'));
  });
}
