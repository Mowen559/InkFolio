import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_condition_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_catalog_category_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_home_sections_loader.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

DeepAppPackage _buildDeepApp({
  dynamic filterOptions,
  Map<String, dynamic> state = const {},
  Map<String, dynamic> pipelines = const {},
}) {
  return DeepAppPackage.fromJson({
    'dslVersion': '3.0',
    'app': {'id': 'test-video', 'name': 'Test Video', 'version': 1},
    'entryPage': 'home',
    'pages': {
      'home': {
        'title': '首页',
        'state': state,
        'root': {
          'id': 'root',
          'type': 'Column',
          'children': [
            if (filterOptions != null)
              {
                'id': 'cat_filter',
                'type': 'FilterBar',
                'props': {'options': filterOptions},
              },
          ],
        },
      },
    },
    'pipelines': pipelines,
  });
}

File? _findYingkeRuleFile() {
  for (final candidate in const [
    '../deepcloud-rules/rules/tool/biecuile-shell-template/rule.json',
    'deepcloud-rules/rules/tool/biecuile-shell-template/rule.json',
  ]) {
    final f = File(candidate);
    if (f.existsSync()) return f;
  }
  return null;
}

DeepNodeDefinition? _findNodeById(DeepNodeDefinition? node, String id) {
  if (node == null) return null;
  if (node.id == id) return node;
  for (final child in node.children) {
    final found = _findNodeById(child, id);
    if (found != null) return found;
  }
  return null;
}

void main() {
  setUp(DslCatalogCategoryHelper.clearProbeCacheForTesting);

  group('DslCatalogCategoryHelper HikerRule', () {
    test('extracts scroll_button and flex_button categories when static className is empty',
        () async {
      final rule = HikerRule(
        id: 'dyn-hiker-1',
        title: '动态分类规则',
        url: 'https://example.com/',
        className: '',
        classUrl: '',
      );
      var fetchCount = 0;
      final cats = await DslCatalogCategoryHelper.extractDynamicHikerCategories(
        rule,
        homeFetcher: (r, rawUrl) async {
          fetchCount += 1;
          return [
            RuleItem(
              title: '搜索',
              url: 'hiker://search',
              colType: ArticleColType.scrollButton,
            ),
            RuleItem(
              title: '<font color="#ff0000">‘‘电影’’</font>',
              url: 'https://example.com/vodtype/1-fypage.html',
              colType: ArticleColType.scrollButton,
            ),
            RuleItem(
              title: '连续剧',
              url: 'https://example.com/vodtype/2-fypage.html',
              colType: ArticleColType.flexButton,
            ),
            RuleItem(
              title: '占位按钮',
              url: 'hiker://empty',
              colType: ArticleColType.scrollButton,
            ),
            RuleItem(
              title: '测试影片A',
              url: 'https://example.com/vod/100.html',
              colType: ArticleColType.movie3,
            ),
          ];
        },
      );

      expect(fetchCount, 1);
      expect(cats, [
        {'label': '电影', 'value': 'https://example.com/vodtype/1-fypage.html'},
        {'label': '连续剧', 'value': 'https://example.com/vodtype/2-fypage.html'},
      ]);
      // Repeated probe within TTL reuses cached home probe Future
      final catsAgain =
          await DslCatalogCategoryHelper.extractDynamicHikerCategories(
        rule,
        homeFetcher: (r, rawUrl) async => fail('Should reuse cached probe'),
      );
      expect(catsAgain.length, 2);
    });

    test('falls back to leading text buttons before media cards if scroll/flex buttons absent',
        () async {
      final rule = HikerRule(
        id: 'dyn-hiker-2',
        title: '前置文本分类',
        url: 'https://example.com/',
        className: '',
        classUrl: '',
      );
      final cats = await DslCatalogCategoryHelper.extractDynamicHikerCategories(
        rule,
        homeFetcher: (r, rawUrl) async => [
          RuleItem(
            title: '推荐',
            url: 'https://example.com/hot',
            colType: ArticleColType.text4,
          ),
          RuleItem(
            title: '动漫',
            url: 'https://example.com/anime',
            colType: ArticleColType.text4,
          ),
          RuleItem(
            title: '正文影片',
            url: 'https://example.com/vod/1',
            colType: ArticleColType.movie3,
          ),
          RuleItem(
            title: '底部查看更多',
            url: 'https://example.com/more',
            colType: ArticleColType.text4,
          ),
        ],
      );

      expect(cats, [
        {'label': '推荐', 'value': 'https://example.com/hot'},
        {'label': '动漫', 'value': 'https://example.com/anime'},
      ]);
    });

    test('uses static className/classUrl without probing homepage', () async {
      final rule = HikerRule(
        id: 'static-hiker',
        title: '静态分类规则',
        url: 'https://example.com/list/fyclass-fypage.html',
        className: '电影&剧集',
        classUrl: '1&2',
      );
      final cats = await DslCatalogCategoryHelper.extractDynamicHikerCategories(
        rule,
        homeFetcher: (_, __) async => fail('Should not execute homepage'),
      );
      expect(cats.length, greaterThanOrEqualTo(2));
      expect(cats.any((e) => e['label'] == '电影' && e['value'] == '1'), isTrue);
    });

    test('resolveHikerListTarget handles dynamic category URL and @rule= sub-script',
        () {
      final urlTarget = DslCatalogCategoryHelper.resolveHikerListTarget(
        'https://example.com/',
        'https://example.com/vodtype/1-fypage.html',
        page: 2,
      );
      expect(urlTarget.currentUrl, 'https://example.com/vodtype/1-2.html');
      expect(urlTarget.codeToExecute, isEmpty);

      final ruleTarget = DslCatalogCategoryHelper.resolveHikerListTarget(
        'https://example.com/',
        'hiker://empty#noHistory#@rule=js:setResult([])',
        page: 1,
      );
      expect(ruleTarget.currentUrl, 'hiker://empty#noHistory#');
      expect(ruleTarget.codeToExecute, 'js:setResult([])');
    });
  });

  group('DslCatalogCategoryHelper DeepApp', () {
    test('resolves FilterBar options bound to state expressions', () async {
      final pkg = _buildDeepApp(
        filterOptions: r'${state.categories}',
        state: {
          'categories': [
            {'label': '全部', 'value': ''},
            {'label': '电影', 'value': 'movie'},
            {'label': '剧集', 'value': 'tv'},
          ],
        },
      );
      final cats =
          await DslCatalogCategoryHelper.extractDynamicDeepAppCategories(
        pkg,
        Dio(),
      );
      expect(cats.length, 3);
      expect(cats[1], {'label': '电影', 'value': 'movie'});
    });

    test('executes fetchCategories pipeline when FilterBar options are absent',
        () async {
      final pkg = _buildDeepApp(
        pipelines: {
          'fetchCategories': {'steps': []},
        },
      );
      final cats =
          await DslCatalogCategoryHelper.extractDynamicDeepAppCategories(
        pkg,
        Dio(),
        pipelineFetcher: (p, name, input) async {
          expect(name, 'fetchCategories');
          return [
            {'name': '动漫', 'id': 'anime'},
            {'name': '综艺', 'id': 'variety'},
          ];
        },
      );
      expect(cats, [
        {'label': '动漫', 'value': 'anime'},
        {'label': '综艺', 'value': 'variety'},
      ]);
    });

    test('returns clean 全部 instead of fake 1/2/3/4 when DeepApp has no categories',
        () async {
      final pkg = _buildDeepApp();
      final cats =
          await DslCatalogCategoryHelper.extractDynamicDeepAppCategories(
        pkg,
        Dio(),
      );
      expect(cats, [
        {'label': '全部', 'value': ''},
      ]);
      expect(DslHomeSectionsLoader.normalizeCategoryOptions(cats), isEmpty);
    });
  });

  group('Yingke template conditional recommend grid', () {
    test('biecuile-shell-template toggles compact vs full recommend grid by categorySections',
        () {
      final file = _findYingkeRuleFile();
      expect(file, isNotNull,
          reason: 'biecuile-shell-template/rule.json should exist in workspace');
      final decoded =
          jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      final pkg = DeepAppPackage.fromJson(decoded);
      final homeRoot = pkg.mobilePages['home']?.root;

      final compactSec = _findNodeById(homeRoot, 'home_recommend_sec');
      final compactGrid = _findNodeById(homeRoot, 'home_recommend_grid');
      final fullSec = _findNodeById(homeRoot, 'home_recommend_full_sec');
      final fullGrid = _findNodeById(homeRoot, 'home_recommend_full_grid');

      expect(compactSec, isNotNull);
      expect(compactGrid?.props['maxItems'], 6);
      expect(fullSec, isNotNull);
      expect(fullGrid?.props.containsKey('maxItems'), isFalse);

      final emptySectionsScope = {
        'state': {'categorySections': []},
      };
      final populatedSectionsScope = {
        'state': {
          'categorySections': [
            {
              'title': '电影',
              'items': [
                {'id': '1', 'title': 'Movie 1'}
              ],
            }
          ],
        },
      };

      expect(
        DslActionConditionHelper.matches(
            compactSec!.visibleWhen, emptySectionsScope),
        isFalse,
      );
      expect(
        DslActionConditionHelper.matches(
            fullSec!.visibleWhen, emptySectionsScope),
        isTrue,
      );
      expect(
        DslActionConditionHelper.matches(
            compactSec.visibleWhen, populatedSectionsScope),
        isTrue,
      );
      expect(
        DslActionConditionHelper.matches(
            fullSec.visibleWhen, populatedSectionsScope),
        isFalse,
      );
    });
  });
}
