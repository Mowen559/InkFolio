import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/deepcloud_spec.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  test('DeepAppPackage 支持 app-shell 识别以及 host-media-catalog / federated-vod-matrix 模板展开', () {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'biecuile-shell', 'name': 'BieCuiLe', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'light'},
      'extendsData': {'template': 'host-media-catalog'},
      'pages': {
        'home': {
          'title': 'BieCuiLe',
          'root': {'id': 'shell_root', 'type': 'SidebarShell'},
        },
      },
    });

    expect(pkg.isAppShell, isTrue);
    expect(pkg.pipelines.containsKey('fetchCategories'), isTrue);
    expect(pkg.pipelines.containsKey('fetchHome'), isTrue);
    expect(pkg.pipelines.containsKey('searchMedia'), isTrue);
    expect(pkg.pipelines.containsKey('fetchDetail'), isTrue);

    final matrixPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'vod-matrix', 'name': '矩阵模板', 'version': 1, 'entryPage': 'home'},
      'extendsData': {'template': 'federated-vod-matrix'},
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'p1', 'type': 'Page'},
        },
      },
    });
    expect(matrixPkg.isAppShell, isFalse);
    expect(matrixPkg.pipelines['fetchHome']!.first['op'], 'federate');
  });

  test('HikerToDeepAdapter 无侵入提取存量海阔小程序分类与标准媒体卡片', () {
    final legacyRule = HikerRule(
      id: 'rule_demo',
      title: '测试海阔影视',
      url: 'https://example.org/list/fyAll-fypage',
      className: '电影&电视剧&动漫',
      classUrl: '1&2&4',
    );
    final cats = HikerToDeepAdapter.extractCategories(legacyRule);
    expect(cats.length, 3);
    expect(cats[0].label, '电影');
    expect(cats[0].value, '1');
    expect(cats[2].label, '动漫');
    expect(cats[2].value, '4');

    final card = HikerToDeepAdapter.fromRuleItem(
      RuleItem(
        title: '大秦文公',
        desc: '4K 更新20集',
        img: 'https://img.example.org/cover.jpg',
        url: 'https://example.org/detail/101',
        colType: ArticleColType.movie3,
      ),
    );
    expect(card.title, '大秦文公');
    expect(card.badge, '4K 更新20集');
    expect(card.action.type, DeepActionType.detail);
  });

  testWidgets('DeepPageRenderer 完整渲染 BieCuiLe 风格自由壳、原地多视图切换与 TV D-Pad 导览', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var activeView = 'home';
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'biecuile-shell', 'name': 'BieCuiLe', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'light'},
      'pages': {
        'home': {
          'title': 'BieCuiLe',
          'root': {
            'id': 'shell',
            'type': 'SidebarShell',
            'props': {
              'brandTitle': 'BieCuiLe',
              'activeValue': r'${state.activeView}',
              'sections': [
                {
                  'title': '媒体库',
                  'items': [
                    {'label': '首页', 'value': 'home', 'icon': 'home'},
                    {'label': '资源', 'value': 'sources', 'icon': 'source'},
                  ],
                },
              ],
              'footerItems': [
                {'label': '设置', 'value': 'settings', 'icon': 'settings'},
              ],
            },
            'onChange': [
              {'type': 'setState', 'patch': {'activeView': r'${event.value}'}},
            ],
            'children': [
              {
                'id': 'views',
                'type': 'ViewSwitch',
                'bind': r'${state.activeView}',
                'children': [
                  {
                    'id': 'v_home',
                    'type': 'Column',
                    'props': {'viewKey': 'home', 'gap': 16},
                    'children': [
                      {
                        'id': 'split1',
                        'type': 'SplitRow',
                        'props': {'ratios': [56, 44], 'gap': 18},
                        'children': [
                          {'id': 'hero1', 'type': 'HeroBanner', 'variant': 'split-poster-card', 'bind': r'${state.items}'},
                          {
                            'id': 'sec_picks',
                            'type': 'Section',
                            'props': {'title': '热门推荐'},
                            'children': [
                              {
                                'id': 'g1',
                                'type': 'Grid',
                                'props': {'columns': {'desktop': 3}, 'maxItems': 3},
                                'bind': r'${state.items}',
                                'itemTemplate': {'id': 'mc1', 'type': 'MediaCard', 'props': {'showCornerRibbon': false}},
                              },
                            ],
                          },
                        ],
                      },
                      {
                        'id': 'rail1',
                        'type': 'Rail',
                        'props': {'cardWidth': 132},
                        'bind': r'${state.items}',
                        'itemTemplate': {'id': 'mc2', 'type': 'MediaCard', 'props': {'showCornerRibbon': false}},
                      },
                    ],
                  },
                  {
                    'id': 'v_sources',
                    'type': 'Column',
                    'props': {'viewKey': 'sources', 'gap': 14},
                    'children': [
                      {'id': 'src_txt', 'type': 'Text', 'props': {'text': '资源管理中心', 'size': '2xl', 'weight': 'bold'}},
                      {
                        'id': 'src_grid',
                        'type': 'Grid',
                        'props': {'columns': {'desktop': 3}},
                        'bind': r'${state.sources}',
                        'itemTemplate': {'id': 'sc1', 'type': 'SourceCard', 'props': {'title': r'${item.title}', 'active': r'${item.active}'}},
                      },
                    ],
                  },
                  {
                    'id': 'v_settings',
                    'type': 'Column',
                    'props': {'viewKey': 'settings', 'centered': true, 'maxWidth': 680},
                    'children': [
                      {
                        'id': 'lg1',
                        'type': 'ListGroup',
                        'children': [
                          {'id': 'lr1', 'type': 'ListRow', 'props': {'icon': 'palette', 'title': '外观', 'subtitle': '深浅色与状态栏', 'trailing': '自动'}},
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        },
      },
    });

    late StateSetter outerSetState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (ctx, setState) {
              outerSetState = setState;
              return DeepPageRenderer(
                pkg: pkg,
                root: pkg.pages['home']!.root,
                state: {
                  'activeView': activeView,
                  'items': const [
                    {'id': '1', 'title': '大秦文公', 'badge': '4K', 'cover': ''},
                    {'id': '2', 'title': '欢迎来龙餐馆', 'badge': '4K', 'cover': ''},
                    {'id': '3', 'title': '仰天一笑', 'badge': '4K', 'cover': ''},
                  ],
                  'sources': const [
                    {'id': 'ysc', 'title': '影视仓多源矩阵', 'active': true, 'statusText': '当前使用'},
                  ],
                },
                onTriggerActions: (acts, {item, index, event}) {
                  if (event != null && event['value'] != null) {
                    outerSetState(() => activeView = '${event['value']}');
                  }
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('BieCuiLe'), findsOneWidget);
    expect(find.text('热门推荐'), findsOneWidget);
    expect(find.text('大秦文公'), findsWidgets);

    // 点击左侧栏「资源」原地无刷新切换视图
    await tester.tap(find.text('资源'));
    await tester.pump();
    expect(find.text('资源管理中心'), findsOneWidget);
    expect(find.text('影视仓多源矩阵'), findsOneWidget);

    // 遥控器 D-Pad 方向键下移到「设置」并按 Enter 激活
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('深浅色与状态栏'), findsOneWidget);
  });

  testWidgets('SidebarShell 支持 tune/local_fire_department 图标映射与无 onChange 时的状态回落切换', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var state = <String, dynamic>{'activeView': 'home'};
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'toolkit-tmdb-scraper', 'name': '影视元数据刮削', 'version': 4, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'light'},
      'pages': {
        'home': {
          'title': '影视元数据刮削',
          'root': {
            'id': 'tmdb_shell',
            'type': 'SidebarShell',
            'props': {
              'brandTitle': 'TMDB 刮削',
              'activeValue': r'${state.activeView}',
              'sections': [
                {
                  'items': [
                    {'label': 'TMDB 刮削', 'value': 'home', 'icon': 'tune'},
                    {'label': '词条刮削检索', 'value': 'explore', 'icon': 'search'},
                    {'label': '热门趋势', 'value': 'trending', 'icon': 'local_fire_department'},
                  ],
                },
              ],
            },
            'children': [
              {
                'id': 'tmdb_views',
                'type': 'ViewSwitch',
                'bind': r'${state.activeView}',
                'children': [
                  {'id': 'v_home', 'type': 'Text', 'props': {'viewKey': 'home', 'text': '主面板'}},
                  {'id': 'v_explore', 'type': 'Text', 'props': {'viewKey': 'explore', 'text': '检索面板'}},
                  {'id': 'v_trending', 'type': 'Text', 'props': {'viewKey': 'trending', 'text': '趋势面板'}},
                ],
              },
            ],
          },
        },
      },
    });

    late StateSetter outerSetState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (ctx, setState) {
              outerSetState = setState;
              return DeepPageRenderer(
                pkg: pkg,
                root: pkg.pages['home']!.root,
                state: state,
                onTriggerActions: (acts, {item, index, event}) {
                  for (final act in acts) {
                    if (act['type'] == 'setState' && act['patch'] is Map) {
                      outerSetState(() => state = {...state, ...Map<String, dynamic>.from(act['patch'])});
                    }
                  }
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    expect(find.byIcon(Icons.local_fire_department_rounded), findsOneWidget);
    expect(find.byIcon(Icons.circle_outlined), findsNothing);
    expect(find.text('主面板'), findsOneWidget);

    await tester.tap(find.text('词条刮削检索'));
    await tester.pump();
    expect(find.text('检索面板'), findsOneWidget);

    await tester.tap(find.text('热门趋势'));
    await tester.pump();
    expect(find.text('趋势面板'), findsOneWidget);
  });
}
