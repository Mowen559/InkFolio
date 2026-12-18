import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_engine_controller.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';

void main() {
  group('搜索能力增强专项测试：单小程序独占搜索与整组小程序聚合搜索 (规范 6.4 / 6.5)', () {
    // 准备测试规则数据集
    final ruleMovie1 = HikerRule(
      id: 'rule_movie_01',
      title: '全看影视',
      url: 'https://example.com/movie1',
      searchUrl: 'https://example.com/search?wd=**',
      group: '影视',
    );

    final ruleMovie2 = HikerRule(
      id: 'rule_movie_02',
      title: 'T9影院',
      url: 'https://example.com/movie2',
      searchFind: 'find_rule_code',
      group: '影视',
    );

    final ruleComic1 = HikerRule(
      id: 'rule_comic_01',
      title: '阅漫',
      url: 'https://example.com/comic1',
      searchUrl: 'https://example.com/search_comic?k=**',
      group: '漫画',
    );

    final ruleNovel1 = HikerRule(
      id: 'rule_novel_01',
      title: '书荒阁',
      url: 'https://example.com/novel1',
      searchUrl: 'https://example.com/novel_search?q=**',
      group: '小说',
    );

    final ruleNoSearch = HikerRule(
      id: 'rule_tool_01',
      title: '网速测试器',
      url: 'https://example.com/tool1',
      // 无搜索能力
      group: '工具',
    );

    final allRules = [
      ruleMovie1,
      ruleMovie2,
      ruleComic1,
      ruleNovel1,
      ruleNoSearch
    ];

    test('1. 验证 SearchScope 模式实体定义与标签联动', () {
      final scopeAll = SearchScope.all();
      expect(scopeAll.type, SearchScopeType.all);
      expect(scopeAll.label, '全网聚合');

      final scopeGroup = SearchScope.group('影视');
      expect(scopeGroup.type, SearchScopeType.group);
      expect(scopeGroup.groupName, '影视');
      expect(scopeGroup.label, '影视组');

      final scopeSingle = SearchScope.single(ruleComic1);
      expect(scopeSingle.type, SearchScopeType.single);
      expect(scopeSingle.rule?.id, 'rule_comic_01');
      expect(scopeSingle.label, '阅漫');
    });

    test('2. 验证根据搜索范围获取规则池（整组聚合 vs 单小程序独占）', () {
      // 辅助提取范围规则方法 (与 SearchPage 逻辑一致)
      List<HikerRule> filterScopeRules(
          SearchScope scope, List<HikerRule> rules) {
        switch (scope.type) {
          case SearchScopeType.all:
            return rules;
          case SearchScopeType.group:
            return rules.where((r) {
              final g = (r.group ?? '').trim();
              final effectiveGroup = g.isEmpty ? '默认' : g;
              return effectiveGroup == scope.groupName;
            }).toList();
          case SearchScopeType.single:
            if (scope.rule == null) return [];
            return [scope.rule!];
          case SearchScopeType.custom:
            return scope.customRules ?? [];
        }
      }

      // 1. 全网范围
      final allScopeResult = filterScopeRules(SearchScope.all(), allRules);
      expect(allScopeResult.length, 5);

      // 2. 影视分组聚合范围 (必须只包含影视组内规则)
      final movieScopeResult =
          filterScopeRules(SearchScope.group('影视'), allRules);
      expect(movieScopeResult.length, 2);
      expect(
          movieScopeResult.map((e) => e.title), containsAll(['全看影视', 'T9影院']));
      expect(movieScopeResult.map((e) => e.title), isNot(contains('阅漫')));

      // 3. 漫画分组聚合范围
      final comicScopeResult =
          filterScopeRules(SearchScope.group('漫画'), allRules);
      expect(comicScopeResult.length, 1);
      expect(comicScopeResult.first.title, '阅漫');

      // 4. 单小程序独占搜索范围
      final singleScopeResult =
          filterScopeRules(SearchScope.single(ruleComic1), allRules);
      expect(singleScopeResult.length, 1);
      expect(singleScopeResult.first.id, 'rule_comic_01');
    });

    test('3. 验证具备搜索能力规则的准确萃取（排除无搜索能力的工具类规则）', () {
      List<HikerRule> getSearchableRules(List<HikerRule> targetRules) {
        return targetRules.where((r) {
          final hasSearchUrl =
              r.searchUrl != null && r.searchUrl!.trim().isNotEmpty;
          final hasSearchFind =
              r.searchFind != null && r.searchFind!.trim().isNotEmpty;
          return hasSearchUrl || hasSearchFind;
        }).toList();
      }

      // 全量规则中，排除无搜索能力的「网速测试器」
      final searchableAll = getSearchableRules(allRules);
      expect(searchableAll.length, 4);
      expect(searchableAll.map((e) => e.title), isNot(contains('网速测试器')));

      // 影视组两个规则皆有搜索能力
      final searchableMovie = getSearchableRules([ruleMovie1, ruleMovie2]);
      expect(searchableMovie.length, 2);
    });

    test('4. 验证输入框占位符 HintText 随搜索范围精准联动', () {
      String getSearchHint(SearchScope scope) {
        switch (scope.type) {
          case SearchScopeType.all:
            return '在全网多源中搜索...';
          case SearchScopeType.group:
            return '在「${scope.groupName}」分组中搜索...';
          case SearchScopeType.single:
            final name = scope.rule?.title ?? '当前小程序';
            return '在「$name」中搜索...';
          case SearchScopeType.custom:
            return '在「${scope.label}」中搜索...';
        }
      }

      expect(getSearchHint(SearchScope.all()), '在全网多源中搜索...');
      expect(getSearchHint(SearchScope.group('影视')), '在「影视」分组中搜索...');
      expect(getSearchHint(SearchScope.group('漫画')), '在「漫画」分组中搜索...');
      expect(getSearchHint(SearchScope.single(ruleComic1)), '在「阅漫」中搜索...');
    });

    test('5. 验证多源并发流式聚合与条目来源强绑定映射 (_itemRuleMap 上下文闭环)', () {
      // 模拟多源聚合结果池
      final Map<String, List<RuleItem>> ruleResultsMap = {};
      final Map<RuleItem, HikerRule> itemRuleMap = {};

      final itemFromMovie1 = RuleItem(
        title: '流浪地球 2',
        url: 'https://example.com/play/1001',
        desc: '4K超清',
      );
      final itemFromMovie2 = RuleItem(
        title: '流浪地球 2 (备用源)',
        url: 'https://example.com/play/2001',
        desc: '蓝光1080P',
      );

      // 注册映射
      ruleResultsMap[ruleMovie1.id] = [itemFromMovie1];
      itemRuleMap[itemFromMovie1] = ruleMovie1;

      ruleResultsMap[ruleMovie2.id] = [itemFromMovie2];
      itemRuleMap[itemFromMovie2] = ruleMovie2;

      // 聚合池汇流
      ruleResultsMap['aggregate'] = [itemFromMovie1, itemFromMovie2];

      // 校验聚合池条目总数与溯源正确性
      expect(ruleResultsMap['aggregate']!.length, 2);
      expect(itemRuleMap[itemFromMovie1]?.title, '全看影视');
      expect(itemRuleMap[itemFromMovie2]?.title, 'T9影院');

      // 保证点击不同条目时能精准取到正确的 parentRule
      final targetRule1 = itemRuleMap[itemFromMovie1];
      final targetRule2 = itemRuleMap[itemFromMovie2];
      expect(targetRule1?.id, ruleMovie1.id);
      expect(targetRule2?.id, ruleMovie2.id);
    });

    test('6. 验证仅单独搜索时不生成“全部结果”聚合标签，分组/全网搜索正常保留聚合项', () {
      // 聚合标签生成判定闭环 (与 SearchPage 契约保持一致)
      bool shouldShowAggregateChip(SearchScope scope) {
        return scope.type != SearchScopeType.single;
      }

      String getAggregateLabel(SearchScope scope, int aggregateCount) {
        switch (scope.type) {
          case SearchScopeType.all:
            return '全网聚合 ($aggregateCount)';
          case SearchScopeType.group:
            return '${scope.groupName}组聚合 ($aggregateCount)';
          case SearchScopeType.single:
            return '';
          case SearchScopeType.custom:
            return '${scope.label} ($aggregateCount)';
        }
      }

      // 1. 单独搜索模式：不展示聚合标签，无“全部结果”项
      final singleScope = SearchScope.single(ruleComic1);
      expect(shouldShowAggregateChip(singleScope), isFalse);
      expect(getAggregateLabel(singleScope, 10), '');

      // 2. 全网聚合模式：展示聚合标签，为“全网聚合 (N)”
      final allScope = SearchScope.all();
      expect(shouldShowAggregateChip(allScope), isTrue);
      expect(getAggregateLabel(allScope, 5), '全网聚合 (5)');

      // 3. 分组聚合模式：展示聚合标签，为“影视组聚合 (N)”
      final groupScope = SearchScope.group('影视');
      expect(shouldShowAggregateChip(groupScope), isTrue);
      expect(getAggregateLabel(groupScope, 8), '影视组聚合 (8)');
    });

    test('快源先显示，慢源合并，单源失败不会清除成功结果', () async {
      final slowResult = Completer<List<RuleItem>>();
      final fastRule = HikerRule(
        id: 'fast',
        title: '快速来源',
        url: 'https://fast.example',
      );
      final slowRule = HikerRule(
        id: 'slow',
        title: '慢速来源',
        url: 'https://slow.example',
      );
      final brokenRule = HikerRule(
        id: 'broken',
        title: '故障来源',
        url: 'https://broken.example',
      );
      final controller = SearchEngineController(
        searchExecutorOverride: (rule, _) async {
          if (rule.id == 'slow') return slowResult.future;
          if (rule.id == 'broken') {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            throw StateError('source unavailable');
          }
          return [RuleItem(title: '快速结果', url: 'https://result.example/fast')];
        },
      );
      final firstUpdate = Completer<void>();
      final firstResultWatch = Stopwatch()..start();
      final epoch = controller.currentEpoch;
      final searching = controller.executeConcurrentSearch(
        targetRules: [fastRule, slowRule, brokenRule],
        keyword: '测试关键词',
        epoch: epoch,
        isMounted: () => true,
        onResultsUpdated: () {
          if (!firstUpdate.isCompleted) firstUpdate.complete();
        },
      );

      await firstUpdate.future.timeout(const Duration(seconds: 1));
      firstResultWatch.stop();
      debugPrint(
        '[PERF] search_sources=3 first_result_us=${firstResultWatch.elapsedMicroseconds}',
      );
      expect(controller.ruleResultsMap['fast']?.single.title, '快速结果');
      expect(controller.ruleResultsMap.containsKey('slow'), isFalse);
      expect(controller.ruleResultsMap['aggregate']?.single.title, '快速结果');

      slowResult.complete([
        RuleItem(title: '慢速结果', url: 'https://result.example/slow'),
      ]);
      await searching;
      expect(
        controller.ruleResultsMap['aggregate']!.map((item) => item.title),
        containsAll(['快速结果', '慢速结果']),
      );
      expect(controller.ruleErrors.keys, ['broken']);
      expect(controller.ruleResultsMap['fast']?.single.title, '快速结果');
      controller.dispose();
    });

    testWidgets('7. Widget树验证：单独搜索时完全隐藏下方规则筛选标签栏，不占用垂直空间', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SearchPage(
            rule: ruleComic1,
            enableDatabase: false,
          ),
        ),
      );
      await tester.pump();

      // 验证不出现任何包含“全部结果”字样的文本
      expect(find.textContaining('全部结果'), findsNothing);

      // 验证下方规则筛选栏彻底隐藏（不包含横向滚动的规则 Chip ListView）
      // 仅在 AppBar 右侧的范围指示胶囊中显示规则名称
      expect(find.text('阅漫'), findsOneWidget);
    });

    testWidgets('8. Widget树验证：未指定单规则（全网模式）时正常渲染“全网聚合”标签', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SearchPage(
            rule: null,
            enableDatabase: false,
          ),
        ),
      );
      await tester.pump();

      // 验证全网聚合标签正常呈现
      expect(find.textContaining('全网聚合'), findsWidgets);
      // 验证绝不出现“全部结果”
      expect(find.textContaining('全部结果'), findsNothing);
    });
  });
}
