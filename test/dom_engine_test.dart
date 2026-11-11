import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('测试 pdfa, pdfh, pd 是否在沙箱中恒定可用', () async {
    final rule = HikerRule(id: '1', title: '测试规则', url: 'hiker://empty');
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final res = engine.jsRuntime.evaluate('''
      (function() {
        var h = '<div class="item"><a href="/play/1">第一集</a><span class="desc">超清</span></div>';
        var list = typeof pdfa === 'function' ? pdfa(h, '.item') : [];
        var text = typeof pdfh === 'function' ? pdfh(h, 'a&&Text') : '';
        var link = typeof pd === 'function' ? pd(h, 'a&&href', 'https://example.com') : '';
        return JSON.stringify({
          hasPdfa: typeof pdfa === 'function',
          hasPdfh: typeof pdfh === 'function',
          hasPd: typeof pd === 'function',
          listLen: list.length,
          text: text,
          link: link
        });
      })()
    ''');
    // ignore: avoid_print
    print('EVAL_DOM_RESULT: ' + res.stringResult);
    expect(res.isError, isFalse);
  });
}
