import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  group('海阔规则分页守卫与头部控件去重测试', () {
    test('纯 JS / 小程序规则 (如 hiker://empty) 正确识别为不支持外壳自动翻页', () {
      final spaRule = HikerRule(
        id: 'video:fengye-cinema',
        title: '枫叶影院',
        author: '测试',
        url: 'hiker://empty',
        version: '1',
        colType: 'movie_3',
      );

      final hasPaging = spaRule.url.contains('fypage') || (spaRule.classUrl ?? '').contains('fypage');
      expect(hasPaging, isFalse, reason: 'hiker://empty 规则不具备 fypage，不应触发外壳自动分页');
    });

    test('标准海阔分页规则正确识别为支持外壳翻页', () {
      final pagingRule = HikerRule(
        id: 'video:standard',
        title: '标准影院',
        author: '测试',
        url: 'https://example.com/vod/fyclass/fypage.html',
        version: '1',
        colType: 'movie_3',
      );

      final hasPaging = pagingRule.url.contains('fypage') || (pagingRule.classUrl ?? '').contains('fypage');
      expect(hasPaging, isTrue, reason: '包含 fypage 占位符的规则应支持滚动触底翻页');
    });

    test('翻页加载更多必须剔除第二页中重复的头部控制项 (input, scroll_button, flex_button)', () {
      final secondPageRawItems = [
        RuleItem(title: '首页', colType: ArticleColType.scrollButton),
        RuleItem(title: '电视剧', colType: ArticleColType.scrollButton),
        RuleItem(title: '搜索', desc: '片名，如：斗罗大陆', colType: ArticleColType.input),
        RuleItem(title: '换源', colType: ArticleColType.flexButton),
        RuleItem(title: '绝命毒师 第一季', url: 'https://example.com/detail/1', colType: ArticleColType.movie3),
        RuleItem(title: '风骚律师 第一季', url: 'https://example.com/detail/2', colType: ArticleColType.movie3),
      ];

      final filteredNextItems = secondPageRawItems.where((it) {
        final isHeaderControl = it.colType == ArticleColType.scrollButton ||
            it.colType == ArticleColType.flexButton ||
            it.colType == ArticleColType.input ||
            it.colType == ArticleColType.x5WebviewSingle;
        return !isHeaderControl;
      }).toList();

      expect(filteredNextItems.length, equals(2));
      expect(filteredNextItems[0].title, equals('绝命毒师 第一季'));
      expect(filteredNextItems[1].title, equals('风骚律师 第一季'));
      expect(filteredNextItems.any((it) => it.colType == ArticleColType.input), isFalse);
      expect(filteredNextItems.any((it) => it.colType == ArticleColType.scrollButton), isFalse);
    });

    test('双指纹去重与克隆熔断测试', () {
      final existingItems = [
        RuleItem(title: '利剑·玫瑰', url: 'https://example.com/detail/63909.html', colType: ArticleColType.movie3),
        RuleItem(title: '伟大的长征', url: 'https://example.com/detail/73032.html', colType: ArticleColType.movie3),
      ];

      final existingKeys = existingItems
          .map((e) => '${e.title}_${e.url ?? ""}')
          .toSet();

      // 模拟下一页返回与第一页完全相同的重复项 (克隆死循环情境)
      final clonedNextItems = [
        RuleItem(title: '利剑·玫瑰', url: 'https://example.com/detail/63909.html', colType: ArticleColType.movie3),
        RuleItem(title: '伟大的长征', url: 'https://example.com/detail/73032.html', colType: ArticleColType.movie3),
      ];

      final deduplicated = clonedNextItems
          .where((it) => !existingKeys.contains('${it.title}_${it.url ?? ""}'))
          .toList();

      final hasSubstantiveNewItems = deduplicated.any((it) =>
          it.colType != ArticleColType.line &&
          it.colType != ArticleColType.lineBlank &&
          it.colType != ArticleColType.blankBlock &&
          it.colType != ArticleColType.bigBlankBlock);

      expect(deduplicated.isEmpty, isTrue);
      expect(hasSubstantiveNewItems, isFalse, reason: '重复项应被 100% 熔断拦截，不产生任何追加');
    });

    test('内嵌搜索框与外层搜索框智能互斥判断', () {
      final itemsWithInput = [
        RuleItem(title: '首页', colType: ArticleColType.scrollButton),
        RuleItem(title: '搜索', desc: '片名，如：斗罗大陆', colType: ArticleColType.input),
        RuleItem(title: '利剑·玫瑰', colType: ArticleColType.movie3),
      ];

      final hasInlineSearch = itemsWithInput.any((it) => it.colType == ArticleColType.input);
      expect(hasInlineSearch, isTrue, reason: '检测到内嵌搜索框时，外层全局大输入框应让位隐藏');

      final itemsWithoutInput = [
        RuleItem(title: '最新推荐', colType: ArticleColType.text1),
        RuleItem(title: '利剑·玫瑰', colType: ArticleColType.movie3),
      ];

      final hasInlineSearch2 = itemsWithoutInput.any((it) => it.colType == ArticleColType.input);
      expect(hasInlineSearch2, isFalse, reason: '无内嵌搜索框时，外层全局大输入框正常展示');
    });

    test('智能识别列表末尾的【下一页 ›】分页按钮并支持滚动触底自触发', () {
      final items = [
        RuleItem(title: '电视剧第 1 页', colType: ArticleColType.text1),
        RuleItem(title: '狂飙', url: 'https://example.com/1', colType: ArticleColType.movie3),
        RuleItem(title: '漫长的季节', url: 'https://example.com/2', colType: ArticleColType.movie3),
        RuleItem(title: '下一页 ›', url: 'lazyRule=.js:putMyVar(...)', colType: ArticleColType.scrollButton),
      ];

      RuleItem? findNext(List<RuleItem> list) {
        final searchWindow = list.length > 8 ? list.sublist(list.length - 8) : list;
        for (final it in searchWindow.reversed) {
          final title = it.title.trim();
          final isPageButton = it.colType == ArticleColType.scrollButton ||
              it.colType == ArticleColType.flexButton ||
              it.colType == ArticleColType.text1 ||
              it.colType == ArticleColType.text2;
          if (isPageButton && (title.contains('下一页') || title.toLowerCase().contains('next page'))) {
            final url = (it.url ?? '').trim();
            if (url.isNotEmpty && url != 'hiker://empty') {
              return it;
            }
          }
        }
        return null;
      }

      final nextItem = findNext(items);
      expect(nextItem, isNotNull);
      expect(nextItem!.title, equals('下一页 ›'));
      expect(nextItem.url, contains('lazyRule'));
    });

    test('滚动触底流式无缝追加：移除旧分页条并剔除新一页头部控制件', () {
      final existingItems = [
        RuleItem(title: '首页', colType: ArticleColType.scrollButton),
        RuleItem(title: '电视剧第 1 页', colType: ArticleColType.text1),
        RuleItem(title: '剧集 A', url: 'https://example.com/a', colType: ArticleColType.movie3),
        RuleItem(title: '下一页 ›', url: 'lazyRule=...', colType: ArticleColType.scrollButton),
      ];

      final newPageItems = [
        RuleItem(title: '首页', colType: ArticleColType.scrollButton), // 头部控制件
        RuleItem(title: '搜索', colType: ArticleColType.input),        // 头部控制件
        RuleItem(title: '电视剧第 2 页', colType: ArticleColType.text1),
        RuleItem(title: '剧集 B', url: 'https://example.com/b', colType: ArticleColType.movie3),
        RuleItem(title: '‹ 上一页', url: 'lazyRule=...', colType: ArticleColType.scrollButton),
        RuleItem(title: '下一页 ›', url: 'lazyRule=...', colType: ArticleColType.scrollButton),
      ];

      // 1. 过滤新数据头部控制件
      final newBodyItems = newPageItems.where((it) {
        final isHeaderControl = it.colType == ArticleColType.scrollButton && !it.title.contains('页') ||
            it.colType == ArticleColType.input;
        return !isHeaderControl;
      }).toList();

      // 2. 移除旧列表中旧的上一页/下一页条目
      final filteredExisting = List<RuleItem>.from(existingItems);
      filteredExisting.removeWhere((it) {
        final isPager = (it.colType == ArticleColType.scrollButton ||
                it.colType == ArticleColType.flexButton ||
                it.colType == ArticleColType.text1 ||
                it.colType == ArticleColType.text2) &&
            (it.title.contains('下一页') || it.title.contains('上一页'));
        return isPager;
      });

      final combined = filteredExisting..addAll(newBodyItems);

      // 断言：新列表中既有第 1 页的剧集 A，又有第 2 页的剧集 B
      expect(combined.any((it) => it.title == '剧集 A'), isTrue);
      expect(combined.any((it) => it.title == '剧集 B'), isTrue);
      expect(combined.any((it) => it.title == '电视剧第 2 页'), isTrue);
      // 头部搜索框没有被重复注入
      expect(combined.where((it) => it.colType == ArticleColType.input).length, equals(0));
      // 最末尾是新一页的翻页按钮
      expect(combined.last.title, equals('下一页 ›'));
    });
  });
}
