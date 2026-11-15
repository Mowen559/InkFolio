import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(r'海阔视界「夸克网盘修」preRule 与 $.extend 兼容套件测试', () {
    test(r'1. 验证真实「夸克网盘修」preRule 的 $.extend 执行成功且 $.movie / $.img / $.audio 挂载正常', () async {
      // 真实夸克网盘修规则的 preRule
      const quarkPreRule = r'''
$.extend({
    movie: ["mp4", "mkv", "avi", "mov", "rmvb", "webm", "flv", "m4v", "m3u8", "ts"],
    img: ["jpg", "png", "jpeg", "gif", "svg", "raw"],
    audio: ["mp3", "flac", "ogg", "m4a", "wav", "opus"]
})
''';

      final rule = HikerRule(
        id: 'quark_pan_fix_test',
        title: '夸克网盘修',
        url: 'hiker://empty',
        preRule: quarkPreRule,
        findRule: 'js:setResult([]);',
      );

      final engine = HikerJsEngine(rule: rule);

      // 初始化沙箱，沙箱初始化过程中会自动触发 executePreRule()
      await engine.initSandbox(
        currentUrl: 'hiker://empty',
        page: 1,
        input: '',
      );

      // 验证 $.movie, $.img, $.audio 已经成功扩展到了全局 $ 对象上
      final evalRet = engine.jsRuntime.evaluate(r'''
        JSON.stringify({
          hasExtend: typeof $.extend === 'function',
          hasMovie: Array.isArray($.movie) && $.movie.length > 0,
          movieIncludesM3u8: $.movie && $.movie.indexOf('m3u8') !== -1,
          hasImg: Array.isArray($.img) && $.img.indexOf('png') !== -1,
          hasAudio: Array.isArray($.audio) && $.audio.indexOf('flac') !== -1,
          windowDollarEqual: window.$ === $,
          globalDollarEqual: global.$ === $
        });
      ''');

      expect(evalRet.isError, false, reason: 'JS 求值不应报错: ${evalRet.stringResult}');
      final map = jsonDecode(evalRet.stringResult) as Map<String, dynamic>;

      expect(map['hasExtend'], true, reason: r'$.extend 必须为函数');
      expect(map['hasMovie'], true, reason: r'$.movie 必须已成功挂载为非空数组');
      expect(map['movieIncludesM3u8'], true, reason: r'$.movie 必须包含 m3u8');
      expect(map['hasImg'], true, reason: r'$.img 必须包含 png');
      expect(map['hasAudio'], true, reason: r'$.audio 必须包含 flac');
      expect(map['windowDollarEqual'], true, reason: r'window.$ 应与 $ 同步');

      engine.dispose();
    });

    test(r'2. 验证 $.extend 的多参数浅拷贝与 deep 深拷贝合并能力', () async {
      final rule = HikerRule(
        id: 'extend_capability_test',
        title: 'Extend测试',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final evalRet = engine.jsRuntime.evaluate(r'''
        var target = { a: 1, nested: { x: 10 } };
        var s1 = { b: 2 };
        var s2 = { nested: { y: 20 } };

        // 浅拷贝合并
        $.extend(target, s1);

        // 深拷贝合并
        $.extend(true, target, s2);

        JSON.stringify({
          a: target.a,
          b: target.b,
          nestedX: target.nested.x,
          nestedY: target.nested.y
        });
      ''');

      expect(evalRet.isError, false);
      final map = jsonDecode(evalRet.stringResult) as Map<String, dynamic>;
      expect(map['a'], 1);
      expect(map['b'], 2);
      expect(map['nestedX'], 10);
      expect(map['nestedY'], 20);

      engine.dispose();
    });

    test(r'3. 验证 $.type 与 $.dateFormat 内置函数功能', () async {
      final rule = HikerRule(
        id: 'helper_funcs_test',
        title: 'Helper测试',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final evalRet = engine.jsRuntime.evaluate(r'''
        var tArr = $.type([]);
        var tObj = $.type({});
        var tNull = $.type(null);
        var tUndef = $.type(undefined);

        // 测试海阔夸克规则中常用的日期格式化: $.dateFormat(ts, 'yyyy-MM-dd')
        var formatted = $.dateFormat(1700000000000, 'yyyy-MM-dd');

        JSON.stringify({
          tArr: tArr,
          tObj: tObj,
          tNull: tNull,
          tUndef: tUndef,
          dateFormatWorks: typeof formatted === 'string' && formatted.length === 10
        });
      ''');

      expect(evalRet.isError, false);
      final map = jsonDecode(evalRet.stringResult) as Map<String, dynamic>;
      expect(map['tArr'], 'array');
      expect(map['tObj'], 'object');
      expect(map['tNull'], 'null');
      expect(map['tUndef'], 'undefined');
      expect(map['dateFormatWorks'], true);

      engine.dispose();
    });
  });
}
