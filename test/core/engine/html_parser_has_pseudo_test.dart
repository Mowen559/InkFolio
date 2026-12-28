import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';

void main() {
  group('HikerHtmlParser :has() selector', () {
    const html = '''
      <html><body>
        <div class="thumbnail"><span data-spcode="a">1</span></div>
        <div class="thumbnail"><span data-spcode="b">2</span></div>
        <div class="thumbnail"><span>3</span></div>
      </body></html>
    ''';

    test('filters descendants by attribute selector', () {
      final items =
          HikerHtmlParser.pdfa(html, 'body&&.thumbnail:has([data-spcode])');
      expect(items.length, 2);
      expect(items.first, contains('data-spcode="a"'));
      expect(items.last, contains('data-spcode="b"'));
    });

    test('works with descendant class selector inside :has()', () {
      final items =
          HikerHtmlParser.pdfa(html, 'body&&.thumbnail:has(span[data-spcode="b"])');
      expect(items.length, 1);
      expect(items.single, contains('data-spcode="b"'));
    });

    test('plain thumbnail selector still returns all cards', () {
      expect(HikerHtmlParser.pdfa(html, 'body&&.thumbnail').length, 3);
    });
  });
}
