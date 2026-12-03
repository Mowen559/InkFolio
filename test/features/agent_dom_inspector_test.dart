import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_dom_inspector.dart';

void main() {
  group('AgentDomInspector', () {
    test('清洗 script/style/事件属性并保留关键选择器属性与列表候选', () {
      const html = '''
      <!doctype html>
      <html>
        <head>
          <title>  示例目录页  </title>
          <style>.x{color:red}</style>
          <script>alert(1)</script>
        </head>
        <body>
          <!-- hidden comment -->
          <ul class="grid">
            <li class="video-card" onclick="evil()" style="margin:0">
              <a href="/v/1" title="第一集"><img data-original="https://img.test/1.jpg" /></a>
            </li>
            <li class="video-card"><a href="/v/2" title="第二集"></a></li>
            <li class="video-card"><a href="/v/3" title="第三集"></a></li>
          </ul>
        </body>
      </html>
      ''';

      final res = AgentDomInspector.inspectHtml(
        html: html,
        url: 'https://example.invalid/list',
      );

      expect(res.title, '示例目录页');
      expect(res.needsManualAction, isFalse);
      expect(res.domSnippet, isNot(contains('alert(1)')));
      expect(res.domSnippet, isNot(contains('color:red')));
      expect(res.domSnippet, isNot(contains('onclick')));
      expect(res.domSnippet, isNot(contains('hidden comment')));
      expect(res.domSnippet, contains('class="video-card"'));
      expect(res.domSnippet, contains('data-original="https://img.test/1.jpg"'));
      expect(res.listCandidates.any((c) => c['selector'] == 'li.video-card' && c['count'] == 3), isTrue);
    });

    test('支持局部 selector 提取与超长裁剪标注', () {
      final items = List.generate(30, (i) => '<div class="row"><a href="/item/$i">条目 $i</a></div>').join();
      final html = '<html><body><header>NAV</header><section id="main">$items</section></body></html>';

      final scoped = AgentDomInspector.inspectHtml(
        html: html,
        url: 'https://example.invalid',
        selector: '#main .row',
        maxLength: 500,
      );

      expect(scoped.matchedCount, 30);
      expect(scoped.domSnippet, isNot(contains('<header>')));
      expect(scoped.truncated, isTrue);
      expect(scoped.domSnippet, contains('truncated'));
    });

    test('检测到 Cloudflare / 人机验证或 401 时标记 needsManualAction', () {
      const cfHtml = '<html><title>Just a moment...</title><body><div class="cf-browser-verification"></div></body></html>';
      final res = AgentDomInspector.inspectHtml(
        html: cfHtml,
        url: 'https://example.invalid',
        statusCode: 403,
      );

      expect(res.needsManualAction, isTrue);
      expect(res.manualActionReason, isNotEmpty);

      final unauth = AgentDomInspector.inspectHtml(
        html: '<html><body>login</body></html>',
        url: 'https://example.invalid',
        statusCode: 401,
      );
      expect(unauth.needsManualAction, isTrue);
    });
  });
}
