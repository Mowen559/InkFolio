import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_dsl_builder.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/router/action_navigation_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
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

    test('7. confirm:// 与 toast:// / copy:// 对 percent 编码中文、标点及混杂字面 % 安全解码', () {
      const encodedConfirm =
          'confirm://%E5%85%A8%E9%87%8F%E5%AF%BC%E5%85%A5%E4%BC%9A%E8%A6%86%E7%9B%96%E5%90%8C%E5%90%8D%E7%9A%84%E5%B7%B2%E5%AD%98%E5%9C%A8%E6%BA%90%EF%BC%8C%E7%A1%AE%E8%AE%A4%E7%BB%A7%E7%BB%AD%EF%BC%9F';
      expect(
        ActionDialogHelper.extractInteractionPrompt(encodedConfirm, defaultPrompt: '是否确认执行该操作？'),
        equals('全量导入会覆盖同名的已存在源，确认继续？'),
      );

      // confirm:// 内含字面 %、逗号与问号时不应误按 select:// 或 ? 参数截断
      expect(
        ActionDialogHelper.extractInteractionPrompt(
          'confirm://%E5%AF%BC%E5%85%A5100%%E6%88%90%E5%8A%9F,%E7%A1%AE%E8%AE%A4%E5%90%97?',
          defaultPrompt: '是否确认执行该操作？',
        ),
        equals('导入100%成功,确认吗?'),
      );

      // 纯选项 select://opt1,opt2 仍保留返回默认标题
      expect(
        ActionDialogHelper.extractInteractionPrompt('select://opt1,opt2', defaultPrompt: '请选择'),
        equals('请选择'),
      );

      // $().confirm(...) 产生的 URL 经 parseScriptAction -> extractInteractionPrompt 端到端解码可读
      final jsRuntime = getJavascriptRuntime();
      jsRuntime.evaluate(HikerDslBuilder.getJsDslShim());
      final evalRes = jsRuntime.evaluate(r'''
        $("confirm", "全量导入会覆盖，确认继续？").confirm(function() { return "toast://ok"; }).toString();
      ''');
      expect(evalRes.isError, isFalse);
      final parsedAction = HikerActionParser.parseScriptAction(evalRes.stringResult);
      expect(parsedAction, isNotNull);
      expect(
        ActionDialogHelper.extractInteractionPrompt(parsedAction!.baseUrl, defaultPrompt: 'fallback'),
        equals('全量导入会覆盖，确认继续？'),
      );
      jsRuntime.dispose();

      // toast:// 与 copy:// 安全解码（含混杂字面 %）
      expect(
        ActionNavigationParser.parseNavigation('toast://%E5%AF%BC%E5%85%A5100%%E5%AE%8C%E6%88%90').url,
        equals('导入100%完成'),
      );
      expect(
        ActionDialogHelper.safeDecodeUriComponent('%E5%A4%8D%E5%88%B6100%'),
        equals('复制100%'),
      );
    });

    testWidgets('8. showConfirmDialog 展示解码后的 confirm:// 中文提示而非 %E5%... 编码文本', (tester) async {
      const encodedConfirm =
          'confirm://%E5%85%A8%E9%87%8F%E5%AF%BC%E5%85%A5%E4%BC%9A%E8%A6%86%E7%9B%96%E5%90%8C%E5%90%8D%E7%9A%84%E5%B7%B2%E5%AD%98%E5%9C%A8%E6%BA%90%EF%BC%8C%E7%A1%AE%E8%AE%A4%E7%BB%A7%E7%BB%AD%EF%BC%9F';
      final prompt = ActionDialogHelper.extractInteractionPrompt(encodedConfirm, defaultPrompt: '是否确认执行该操作？');
      bool? confirmed;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  confirmed = await ActionDialogHelper.showConfirmDialog(ctx, message: prompt);
                },
                child: const Text('trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();

      expect(find.text('提示'), findsOneWidget);
      expect(find.text('全量导入会覆盖同名的已存在源，确认继续？'), findsOneWidget);
      expect(find.textContaining('%E5%'), findsNothing);

      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(confirmed, isTrue);
    });

    test(r'9. $(options).select 无标题且选项含 ?pwd=、@、#、逗号时不会把前几项误判为标题或截断选项', () {
      final jsRuntime = getJavascriptRuntime();
      jsRuntime.evaluate(HikerDslBuilder.getJsDslShim());

      const script = r'''
        (function() {
          var select = [
            "38bd108cfaa9",
            "fb48d51b00a0",
            "1PqNRMrc-Z...?pwd=wogg",
            "1RTrrSWfpFaMj0BvJPnlh0Q?pwd=ax8w"
          ];
          return $(select).select(function() { return input; }).toString();
        })()
      ''';
      final res = jsRuntime.evaluate(script);
      expect(res.isError, isFalse);
      final selectUrl = res.stringResult;

      final action = HikerActionParser.parseScriptAction(selectUrl);
      expect(action, isNotNull);
      expect(action!.marker, equals('select'));

      final prompt = ActionDialogHelper.extractInteractionPrompt(
        action.baseUrl,
        defaultPrompt: '请选择',
      );
      expect(prompt, equals('请选择'));

      final opts = ActionDialogHelper.extractSelectOptions(action.baseUrl);
      expect(
        opts,
        equals([
          '38bd108cfaa9',
          'fb48d51b00a0',
          '1PqNRMrc-Z...?pwd=wogg',
          '1RTrrSWfpFaMj0BvJPnlh0Q?pwd=ax8w',
        ]),
      );

      // 含逗号、@、# 的选项同样完整保留且不丢失
      final specialRes = jsRuntime.evaluate(r'''
        $(["线路A, 1080P", "user@mirror#2?pwd=123"]).select(function() { return input; }).toString()
      ''');
      expect(specialRes.isError, isFalse);
      final specialAction = HikerActionParser.parseScriptAction(specialRes.stringResult);
      expect(specialAction, isNotNull);
      expect(
        ActionDialogHelper.extractSelectOptions(specialAction!.baseUrl),
        equals(['线路A, 1080P', 'user@mirror#2?pwd=123']),
      );

      // 兼容裸未编码旧格式：无标题 select:// 时不把含 ?pwd= 的项前段误判为标题
      const legacyUnencoded =
          'select://38bd108cfaa9,fb48d51b00a0,1PqNRMrc-Z...?pwd=wogg,1RTrrSWfpFaMj0BvJPnlh0Q?pwd=ax8w@lazyRule=.js:input';
      expect(
        ActionDialogHelper.extractInteractionPrompt(legacyUnencoded, defaultPrompt: '请选择'),
        equals('请选择'),
      );
      expect(
        ActionDialogHelper.extractSelectOptions(legacyUnencoded),
        equals([
          '38bd108cfaa9',
          'fb48d51b00a0',
          '1PqNRMrc-Z...?pwd=wogg',
          '1RTrrSWfpFaMj0BvJPnlh0Q?pwd=ax8w',
        ]),
      );

      // 兼容全编码无标题格式：select://opt1%2Copt2
      const encodedNoTitle = 'select://%E9%80%89%E9%A1%B91%2C%E9%80%89%E9%A1%B92';
      expect(
        ActionDialogHelper.extractInteractionPrompt(encodedNoTitle, defaultPrompt: '请选择'),
        equals('请选择'),
      );
      expect(
        ActionDialogHelper.extractSelectOptions(encodedNoTitle),
        equals(['选项1', '选项2']),
      );

      jsRuntime.dispose();
    });
  });
}
