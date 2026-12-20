import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_facet_filter_sheet.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_form_widgets.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_poster_marquee.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_season_episode_picker.dart';

void main() {
  test('表单控件读取只读表单的默认值且不改写宿主 Map', () {
    final switchWidget = DslFormSwitch.fromProps(
      nodeId: 'reduce-motion',
      props: const {'defaultValue': true},
      form: const {},
    );
    final selectWidget = DslFormSelect.fromProps(
      nodeId: 'sort-order',
      props: const {
        'defaultValue': 'recent',
        'options': [
          {'value': 'recent', 'label': '最近'},
          {'value': 'popular', 'label': '热门'},
        ],
      },
      form: const {},
    );

    expect(switchWidget.value, isTrue);
    expect(selectWidget.selectedValue, 'recent');
  });

  testWidgets('海报氛围层在减少动态效果下仍展示静态占位', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: const Scaffold(
          body: DslPosterMarquee(
            items: [],
            props: {'rows': 2, 'reduceMotion': true},
          ),
        ),
      ),
    ));
    expect(find.byType(DslPosterMarquee), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('多组筛选先编辑草稿，应用时一次提交', (tester) async {
    Map<String, List<String>>? applied;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DslFacetFilterSheet(
          groups: const [
            {
              'id': 'genre',
              'title': '类型',
              'options': [
                {'id': 'drama', 'label': '剧情'},
              ],
            },
          ],
          props: const {'title': '作品筛选'},
          onApply: (value) => applied = value,
        ),
      ),
    ));

    await tester.tap(find.text('作品筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧情'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    expect(applied, {
      'genre': ['drama']
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('重置恢复规则默认值，确认前不提交', (tester) async {
    Map<String, List<String>>? applied;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DslFacetFilterSheet(
          groups: const [
            {
              'id': 'genre',
              'title': '类型',
              'options': [
                {'id': 'drama', 'label': '剧情'},
                {'id': 'comedy', 'label': '喜剧'},
              ],
            },
          ],
          props: const {
            'title': '作品筛选',
            'selected': {
              'genre': ['drama']
            },
            'defaults': {
              'genre': ['comedy']
            },
          },
          onApply: (value) => applied = value,
        ),
      ),
    ));

    await tester.tap(find.text('作品筛选 · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    expect(applied, isNull);
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    expect(applied, {
      'genre': ['comedy']
    });
  });

  testWidgets('分季选集按集 ID 触发播放动作', (tester) async {
    final tapped = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DslSeasonEpisodePicker(
          seasons: const [
            {
              'id': 'season-a',
              'title': '第一季',
              'episodes': [
                {
                  'id': 'episode-a1',
                  'name': '第 01 集',
                  'url': 'media://sample-a1'
                },
                {
                  'id': 'episode-a1',
                  'name': '重复集',
                  'url': 'media://sample-duplicate'
                },
              ],
            },
            {
              'id': 'season-b',
              'title': '第二季',
              'episodes': [
                {
                  'id': 'episode-b1',
                  'name': '第 01 集',
                  'url': 'media://sample-b1'
                },
              ],
            },
            {'id': 'season-b', 'title': '重复分季', 'episodes': []},
          ],
          props: const {'seasonLayout': 'tabs', 'episodeLayout': 'grid'},
          onEpisodeTap: (episode, _) => tapped.add(episode),
        ),
      ),
    ));

    await tester.tap(find.text('第二季'));
    await tester.pumpAndSettle();
    expect(find.text('重复分季'), findsNothing);
    await tester.tap(find.text('第 01 集'));
    expect(tapped.single['id'], 'episode-b1');
    expect(tapped.single['url'], 'media://sample-b1');
    expect(tester.takeException(), isNull);
  });
}
