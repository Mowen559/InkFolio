import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('验证聚阅 toerji 函数与 \$.toString、\$().rule 闭环无异常执行', () async {
    final rule = HikerRule(
      id: 'test_juyue',
      title: '聚阅',
      url: 'hiker://empty',
      findRule: 'js:[]',
    );

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty');

    // 仿真聚阅 SrcJuMethod.js 中的 toerji 函数与调用流程
    final testScript = r'''
      js:
      // 1. 测试 $.toString 在有参和无参下的表现
      var toStrNative = $.toString();
      var toStrWithFn = $.toString((caseData, refresh) => { return caseData.title + '_' + refresh; }, { title: '遮天' }, true);

      // 2. 模拟聚阅 toerji 函数核心代码
      var item = {
        title: '遮天 第03集',
        url: 'https://example.com/play/12345.html',
        col_type: 'movie_1'
      };
      var jkdata = {
        name: '酷云',
        type: '影视',
        url: 'https://example.com'
      };

      var errorOccurred = null;
      try {
        // 模拟 toerji 处理
        item.url = $("hiker://empty?type=" + jkdata.type + "&page=fypage#autoCache#").rule(() => {
          require(config.聚阅);
          erji();
        });

        // 模拟加入收藏菜单
        var caseData = {
          type: '一级列表',
          title: item.title,
          params: { url: item.url }
        };
        var caseid = md5(caseData.title + (caseData.params.url + '').split('&')[0]);
        var longClickJs = $.toString((id, refresh) => {
          return id;
        }, caseid, false);

        item.extra = {
          caseid: caseid,
          longClickJs: longClickJs
        };
      } catch (e) {
        errorOccurred = e.message;
      }

      setResult([
        {
          title: errorOccurred || 'SUCCESS',
          url: item.url ? item.url.toString() : '',
          extra: item.extra
        }
      ]);
    ''';

    final result = await engine.executeCode(testScript);
    expect(result.isNotEmpty, isTrue);
    expect(result[0].title, equals('SUCCESS'));
    expect(result[0].url?.contains('@rule='), isTrue);

    engine.dispose();
  });
}

