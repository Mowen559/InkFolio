import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';

void main() {
  group('HikerHtmlParser 宽松属性选择器兼容', () {
    const html = '''
<!DOCTYPE html>
<html>
<head>
  <meta property="og:image" content="https://d.surrit.com/dldss-590/cover-n.jpg">
  <meta name="description" content="demo">
</head>
<body>
  <a href="https://missav.live/cn/dldss-590">detail</a>
</body>
</html>
''';

    test('未加引号且含冒号的属性值 [property=og:image] 可正常提取', () {
      expect(
        HikerHtmlParser.pdfh(html, 'meta[property=og:image]&&content'),
        'https://d.surrit.com/dldss-590/cover-n.jpg',
      );
      expect(
        HikerHtmlParser.pdfh(html, 'meta[property="og:image"]&&content'),
        'https://d.surrit.com/dldss-590/cover-n.jpg',
      );
      expect(
        HikerHtmlParser.selectElements(html, 'meta[property=og:image]').length,
        1,
      );
    });

    test('常规属性值与普通 CSS 选择器保持原有行为', () {
      expect(
        HikerHtmlParser.selectElements(html, 'meta[name=description]').length,
        1,
      );
      expect(
        HikerHtmlParser.pdfh(html, 'body&&a&&Text'),
        'detail',
      );
      expect(
        HikerHtmlParser.pdfh(html, 'a[href="https://missav.live/cn/dldss-590"]&&Text'),
        'detail',
      );
    });
  });
}
