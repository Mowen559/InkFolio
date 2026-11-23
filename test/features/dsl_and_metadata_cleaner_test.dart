import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_dsl_builder.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/player/models/audio_metadata_cleaner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔原生 DSL 链式语法与 URL 构造测试', () {
    test(r'1. $(options, col, title, defaultIndex).select 构造海阔规范的 select:// URL', () {
      final jsRuntime = getJavascriptRuntime();
      jsRuntime.evaluate(HikerDslBuilder.getJsDslShim());

      const script = r'''
        (function() {
          var url = $(["本地接口管理", "显示快速分组", "切换选源插件"], 1, "请选择操作").select(function() {
            return 'selected:' + input + ', index:' + MY_INDEX;
          });
          return url.toString();
        })()
      ''';
      final res = jsRuntime.evaluate(script);
      expect(res.isError, isFalse);
      final urlStr = res.stringResult;
      expect(urlStr.startsWith('select://'), isTrue);
      expect(urlStr.contains('本地接口管理,显示快速分组,切换选源插件'), isTrue);
      expect(urlStr.contains('@lazyRule='), isTrue);
      jsRuntime.dispose();
    });

    test('2. ActionDialogHelper.extractSelectOptions 能够正确解析带 title 与直连的 select:// 格式', () {
      const urlWithTitle = 'select://请选择操作?源1,源2,源3@lazyRule=.js:...';
      final opts1 = ActionDialogHelper.extractSelectOptions(urlWithTitle);
      expect(opts1, equals(['源1', '源2', '源3']));

      const urlWithoutTitle = 'select://源A,源B,源C@lazyRule=.js:...';
      final opts2 = ActionDialogHelper.extractSelectOptions(urlWithoutTitle);
      expect(opts2, equals(['源A', '源B', '源C']));

      const urlWithAndSep = 'select://title?opt1&&opt2&&opt3';
      final opts3 = ActionDialogHelper.extractSelectOptions(urlWithAndSep);
      expect(opts3, equals(['opt1', 'opt2', 'opt3']));
    });

    test('3. AudioMetadataCleaner 能够深度剥离多重连续引号与复杂嵌套 HTML 标签', () {
      const dirty1 = '"""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small>';
      final clean1 = AudioMetadataCleaner.cleanTitle(dirty1, fallbackTitle: '溜声音乐');
      expect(clean1, equals('溜声音乐'));

      const dirty2 = '"""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small> 晴天 - 周杰伦';
      final clean2 = AudioMetadataCleaner.cleanTitle(dirty2);
      expect(clean2, equals('晴天 - 周杰伦'));
    });

    test('4. healDestructuringArrowFunctions 能够自动自愈省略外层圆括号的非标解构箭头函数并在 JS 运行时正确求值', () {
      const rawCode = r'''
        var list = [['a', '1'], ['b', '2']];
        var out = [];
        list.map([path, name] => {
          out.push(path + ':' + name);
        });
        out.join(',');
      ''';

      final healedCode = JsCodeSanitizer.healDestructuringArrowFunctions(rawCode);
      expect(healedCode.contains('([path, name]) =>'), isTrue);

      final jsRuntime = getJavascriptRuntime();
      final res = jsRuntime.evaluate(healedCode);
      expect(res.isError, isFalse);
      expect(res.stringResult, equals('a:1,b:2'));
      jsRuntime.dispose();
    });

    test('5. healDestructuringArrowFunctions 针对多变量解构和对象解构也能正确自愈', () {
      const code1 = r'[a, b, c, e, f] => { return a + b + c + e + f; }';
      expect(JsCodeSanitizer.healDestructuringArrowFunctions(code1), equals(r'([a, b, c, e, f]) => { return a + b + c + e + f; }'));

      const code2 = r'{a, b} => a + b';
      expect(JsCodeSanitizer.healDestructuringArrowFunctions(code2), equals(r'({a, b}) => a + b'));
    });

    test('6. 真实复现《歌词适配》kw 子页面中的非标箭头语法求值通过', () {
      const realKwCode = r'''
        var mvinfo = { formats: '|MP4BD|MP4HV' };
        var _mvmat = (path) => mvinfo.formats.match('\\|MP4' + path);
        var urls = [];
        var names = [];
        [
            ['BD', '【蓝光】 1080P'],
            ['UL', '【超清】 720P'],
            ['HV', '【高清】 480P'],
            ['', '【标清】 360P'],
            ['L', '【流畅】 240P'],
        ].map([path, name] => {
            if (_mvmat(path)) {
                urls.push('http://test/' + path);
                names.push(name);
            }
        });
        names.join(';');
      ''';

      final healed = JsCodeSanitizer.healDestructuringArrowFunctions(realKwCode);
      final jsRuntime = getJavascriptRuntime();
      final res = jsRuntime.evaluate(healed);
      expect(res.isError, isFalse);
      expect(res.stringResult, equals('【蓝光】 1080P;【高清】 480P;【标清】 360P'));
      jsRuntime.dispose();
    });
  });
}
