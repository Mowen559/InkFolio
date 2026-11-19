import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';
import 'package:deepcloud_mobile/core/engine/hiker_js_shims.dart';

void main() {
  group('Hiker Dual-Platform Missing Core APIs Parity Test', () {
    test('HikerHtmlParser xpathQuery extracts node text and arrays', () {
      const xml = '''
        <bookstore>
          <book>
            <title lang="eng">Harry Potter</title>
            <price>29.99</price>
          </book>
          <book>
            <title lang="zh">海阔视界指南</title>
            <price>39.95</price>
          </book>
        </bookstore>
      ''';

      // 单节点提取
      final single = HikerHtmlParser.xpathQuery(xml, '//title[@lang="zh"]', array: false);
      expect(single, '海阔视界指南');

      // 数组提取
      final array = HikerHtmlParser.xpathQuery(xml, '//price', array: true) as List<dynamic>;
      expect(array.length, 2);
      expect(array[0], '29.99');
      expect(array[1], '39.95');
    });

    test('HikerHtmlParser resolveUrl joins paths properly', () {
      expect(
        HikerHtmlParser.resolveUrl('../res/logo.png', 'https://example.com/dir/sub/index.html'),
        'https://example.com/dir/res/logo.png',
      );
      expect(
        HikerHtmlParser.resolveUrl('/root/path', 'https://example.com/dir/index.html'),
        'https://example.com/root/path',
      );
      expect(
        HikerHtmlParser.resolveUrl('https://other.com/a.png', 'https://example.com/dir/'),
        'https://other.com/a.png',
      );
    });

    test('HikerJsShims script contains all required core API definitions', () {
      final shim = HikerJsShims.getCookieAndFetchEnvelopeShim();

      // DOM 别名
      expect(shim.contains('global._pdfh = function'), isTrue);
      expect(shim.contains('global._pd = function'), isTrue);
      expect(shim.contains('global._pdfa = function'), isTrue);
      expect(shim.contains('global._pdfl = function'), isTrue);
      expect(shim.contains('global.joinUrl = function'), isTrue);
      expect(shim.contains('global.combinPath = global.joinUrl'), isTrue);

      // 哈希与编解码
      expect(shim.contains('global.md5 = function'), isTrue);
      expect(shim.contains('global.decodeStr = function'), isTrue);
      expect(shim.contains('global.encodeStr = function'), isTrue);

      // 列表项检索与变量自省
      expect(shim.contains('global._findItem = function'), isTrue);
      expect(shim.contains('global._findItemsByCls = function'), isTrue);
      expect(shim.contains('global.listMyVarKeys = function'), isTrue);

      // XPath 解析
      expect(shim.contains('global.xpath = function'), isTrue);
      expect(shim.contains('global.xpathArray = function'), isTrue);
      expect(shim.contains('global.xpa = global.xpathArray'), isTrue);

      // 常用生命周期与专用提交
      expect(shim.contains('global.setStrResult = function'), isTrue);
      expect(shim.contains('global.setSearchResult = function'), isTrue);
      expect(shim.contains('global.setLastChapterResult = function'), isTrue);
      expect(shim.contains('global.postRequest = global.post'), isTrue);
      expect(shim.contains('global.refreshVideoSource = function'), isTrue);
      expect(shim.contains('global.getPageTitle = function'), isTrue);
    });
  });
}
