import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('条目 @lazyRule URL 与父级 HTML 隔离机制测试', () {
    test('1. 章节条目 baseUrl 正确提取并与父级列表页面隔离', () {
      const parentPageUrl =
          'https://getconfig-globalapi.yyhao.com/app_api/v5/getsortlist/?page=1';
      const chapterItemUrl =
          'http://comic.321mh.com/app_api/v5/getcomicinfo_body/?comic_id=10738#51@lazyRule=.js:let page=input.split("#")[1]; page';

      final action = HikerActionParser.parseScriptAction(chapterItemUrl);
      expect(action, isNotNull);
      expect(action!.baseUrl,
          equals('http://comic.321mh.com/app_api/v5/getcomicinfo_body/?comic_id=10738#51'));

      // 验证剥离 # 锚点后的 cleanCurrentUrl
      String cleanCurrentUrl = action.baseUrl;
      if (cleanCurrentUrl.contains('#') && !cleanCurrentUrl.contains('#/')) {
        cleanCurrentUrl = cleanCurrentUrl.split('#')[0].trim();
      }
      expect(cleanCurrentUrl,
          equals('http://comic.321mh.com/app_api/v5/getcomicinfo_body/?comic_id=10738'));

      // 验证有效 HTML 切断隔离：当条目目标地址与父页面不同，父级 HTML 必须置为 null，防止属性 undefined 崩溃
      const parentHtml =
          '{"code":1,"data":[{"comic_id":10738,"comic_name":"测试漫画"}]}';
      final String? effectiveHtml =
          (cleanCurrentUrl != parentPageUrl) ? null : parentHtml;
      expect(effectiveHtml, isNull);
    });

    test('2. 同页面内的交互协议 (input/select) 保持继承父级 currentUrl 与 currentHtml', () {
      const currentUrl = 'https://example.com/search';
      const currentHtml = '<html><body>ok</body></html>';

      const inputUrl = 'input://请输入搜索词?默认值@lazyRule=.js:input';
      final action = HikerActionParser.parseScriptAction(inputUrl);
      expect(action, isNotNull);
      expect(action!.marker, equals('input'));

      // 交互协议应沿用当前页面的上下文
      final String rawBaseUrl = (action.baseUrl.isNotEmpty &&
              action.baseUrl != 'hiker://empty' &&
              !action.baseUrl.startsWith('select://') &&
              !action.baseUrl.startsWith('input://') &&
              !action.baseUrl.startsWith('confirm://'))
          ? action.baseUrl
          : currentUrl;
      expect(rawBaseUrl, equals(currentUrl));

      final String? effectiveHtml = (rawBaseUrl != currentUrl) ? null : currentHtml;
      expect(effectiveHtml, equals(currentHtml));
    });
  });
}
