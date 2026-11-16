import 'dart:convert';

import 'package:deepcloud_mobile/core/engine/html_parser.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

const _html = '''
<main>
  <article class="featured"><h2>First<small>Ad</small></h2>
    <div class="links--primary"><a href="../first">  Play  </a></div>
  </article>
  <article><h2>Second</h2><a href="/second">Play</a></article>
  <article><h2>Third</h2><a href="/third">Play</a></article>
  <aside><a href="/extra">External</a></aside>
</main>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('compound selectors reuse rows and support Hiker field syntax', () {
    final rows = HikerHtmlParser.selectElements(_html, 'main&&article,0:2');
    expect(rows, hasLength(2));
    expect(HikerHtmlParser.pdfh(rows.first, 'article&&class'), 'featured');
    expect(
      HikerHtmlParser.pdfh(
          rows.first, '.missing||.links--primary > a&&data-url||Attrhref'),
      '../first',
    );
    expect(HikerHtmlParser.pdfh(rows.first, 'h2--small&&Text'), 'First');
    expect(HikerHtmlParser.pdfh(rows.first, 'h2&&Text'), 'FirstAd');
    expect(
      HikerHtmlParser.pdfa(_html, 'article,1:-1||aside'),
      [contains('Second'), contains('External')],
    );
    expect(HikerHtmlParser.pdfa(_html, 'article,10'), isEmpty);
  });

  test('QuickJS rules use Hiker selectors, aliases and URL resolution',
      () async {
    final rule = HikerRule(
      id: 'dom-native-compat',
      title: 'DOM compatibility',
      url: 'hiker://empty',
    );
    final engine = HikerJsEngine(rule: rule);
    addTearDown(engine.dispose);
    await engine.initSandbox(currentUrl: rule.url, initialHtml: _html);

    final items = await engine.executeCode('''
js:
var html = ${jsonEncode(_html)};
var row = parseDomForArray(html, 'main&&article,0:1')[0];
setResult([{
  title: pdfh(html, 'aside:invalid(||article,-1&&h2&&Text'),
  desc: parseDomForHtml(row, 'h2--small&&Text') + ':' +
        pdfa(html, 'article&&h2&&Text').length + ':' +
        pdfh(row, 'h2&&Text'),
  url: parseDom(row, '.links--primary > a&&data-url||Attrhref', 'https://example.test/media/page'),
  pic_url: pd('<img src="//img.example.test/a.jpg">', 'img&&src', 'http://example.test/')
}]);
''');
    expect(items, hasLength(1));
    expect(items.single.title, 'Third');
    expect(items.single.desc, 'First:3:FirstAd');
    expect(items.single.url, 'https://example.test/first');
    expect(items.single.img, 'http://img.example.test/a.jpg');
  });
}
