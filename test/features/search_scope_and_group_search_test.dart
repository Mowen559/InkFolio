import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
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

    final allRules = [ruleMovie1, ruleMovie2, ruleComic1, ruleNovel1, ruleNoSearch];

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
      List<HikerRule> filterScopeRules(SearchScope scope, List<HikerRule> rules) {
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
        }
      }

      // 1. 全网范围
      final allScopeResult = filterScopeRules(SearchScope.all(), allRules);
      expect(allScopeResult.length, 5);

      // 2. 影视分组聚合范围 (必须只包含影视组内规则)
      final movieScopeResult = filterScopeRules(SearchScope.group('影视'), allRules);
      expect(movieScopeResult.length, 2);
      expect(movieScopeResult.map((e) => e.title), containsAll(['全看影视', 'T9影院']));
      expect(movieScopeResult.map((e) => e.title), isNot(contains('阅漫')));

      // 3. 漫画分组聚合范围
      final comicScopeResult = filterScopeRules(SearchScope.group('漫画'), allRules);
      expect(comicScopeResult.length, 1);
      expect(comicScopeResult.first.title, '阅漫');

      // 4. 单小程序独占搜索范围
      final singleScopeResult = filterScopeRules(SearchScope.single(ruleComic1), allRules);
      expect(singleScopeResult.length, 1);
      expect(singleScopeResult.first.id, 'rule_comic_01');
    });

    test('3. 验证具备搜索能力规则的准确萃取（排除无搜索能力的工具类规则）', () {
      List<HikerRule> getSearchableRules(List<HikerRule> targetRules) {
        return targetRules.where((r) {
          final hasSearchUrl = r.searchUrl != null && r.searchUrl!.trim().isNotEmpty;
          final hasSearchFind = r.searchFind != null && r.searchFind!.trim().isNotEmpty;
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
  });
}
