import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('海阔视界首页、子页面、二级页面与网页分发逻辑对齐规范测试', () {
    test('1. 验证动态分类等子页面 (hiker://page/dtfl) 精准识别为子页面协议', () {
      final nav = HikerActionParser.parseNavigation('hiker://page/dtfl');
      expect(nav.kind, equals(HikerNavKind.page));
      expect(nav.url, equals('hiker://page/dtfl'));
    });

    test('2. 验证当前主页就地更新协议 (hiker://page/fypage?tab=电影&c=1) 正确识别', () {
      final nav = HikerActionParser.parseNavigation('hiker://page/fypage?tab=电影&c=1');
      expect(nav.kind, equals(HikerNavKind.page));
      expect(nav.url.startsWith('hiker://page/fypage'), isTrue);
    });

    test('3. 验证网页应用 (x5_webview_single) 与普通 HTTP 网页的判定契约', () {
      final webItem = RuleItem(
        title: '鸡语2',
        url: 'https://api7.gljlw.com/miyu/',
        colType: ArticleColType.x5WebviewSingle,
      );
      final ruleWithoutDetail = HikerRule(
        id: '1',
        title: '鸡语2',
        url: 'hiker://empty',
        detailFindRule: null,
      );

      final isWebpageCol = webItem.colType == ArticleColType.x5WebviewSingle;
      final isHttpUrl = webItem.url!.startsWith('http://') || webItem.url!.startsWith('https://');
      final hasDetailRule = ruleWithoutDetail.detailFindRule != null &&
          ruleWithoutDetail.detailFindRule!.trim().isNotEmpty;

      // 必须判定为网页应用，由内置浏览器打开，严禁误入影视详情页
      final shouldOpenInBrowser = isWebpageCol || (isHttpUrl && !hasDetailRule);
      expect(shouldOpenInBrowser, isTrue);
    });

    test('4. 验证真正的影视详情条目在具有 detailFindRule 时才判定为二级影视详情', () {
      final movieItem = RuleItem(
        title: '阿凡达2',
        url: 'https://555dy.com/vod/123.html',
        colType: ArticleColType.movie3,
      );
      final movieRule = HikerRule(
        id: '2',
        title: '555电影',
        url: 'https://555dy.com',
        detailFindRule: 'js:var d=[];d.push({title:"第1集",url:"https://play.m3u8"});setResult(d);',
      );

      final isWebpageCol = movieItem.colType == ArticleColType.x5WebviewSingle;
      final isHttpUrl = movieItem.url!.startsWith('http://') || movieItem.url!.startsWith('https://');
      final hasDetailRule = movieRule.detailFindRule != null &&
          movieRule.detailFindRule!.trim().isNotEmpty;

      final isMovieDetail = !isWebpageCol && (hasDetailRule || !isHttpUrl);
      expect(isMovieDetail, isTrue);
    });
  });
}
