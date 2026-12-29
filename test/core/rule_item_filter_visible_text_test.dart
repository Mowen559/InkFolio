import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/rule_item_filter.dart';

void main() {
  group('RuleItemFilter 可见文本过滤', () {
    test('仅含样式标签和装饰引号的空 movie_1_vertical_pic 被过滤', () {
      final items = [
        RuleItem(
          title: '““””<font color="#FF1493"><big></big></font>',
          desc: '““””<font color="#4169E1"><big></big></font>\n<big><font color="#00CED1"></font></big>',
          url: 'hiker://empty',
          colType: ArticleColType.movie1VerticalPic,
        ),
        RuleItem(
          title: '正常影片',
          url: 'https://example.invalid/v/1',
          colType: ArticleColType.movie2,
        ),
      ];

      final filtered = RuleItemFilter.filterDisplayItems(
        items: items,
        isRootHome: false,
        hideRuleSearch: false,
      );
      expect(filtered.length, 1);
      expect(filtered.single.title, '正常影片');
    });

    test('有可见标题或图片的条目保留', () {
      final items = [
        RuleItem(
          title: '<font color="#FF1493">三上悠亚</font>',
          url: 'https://example.invalid/a',
          colType: ArticleColType.movie1VerticalPic,
        ),
        RuleItem(
          title: '',
          img: 'https://example.invalid/a.jpg',
          url: 'https://example.invalid/a',
          colType: ArticleColType.pic1Full,
        ),
        RuleItem(
          title: 'null',
          desc: '&nbsp;',
          url: 'hiker://empty',
          colType: ArticleColType.text1,
        ),
      ];

      final filtered = RuleItemFilter.filterDisplayItems(
        items: items,
        isRootHome: false,
        hideRuleSearch: false,
      );
      expect(filtered.length, 2);
    });
  });
}
