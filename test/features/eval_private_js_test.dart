import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('HikerJsEngine 支持 aesEncode / aesDecode 与 evalPrivateJS 私有脚本解密执行', () async {
    final rule = HikerRule(
      id: 'test_private_js',
      title: '瓜子影视测试',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      var cipher = aesEncode('hk6666666109', 'setResult([{ title: "解密成功", url: "https://example.com/ok", col_type: "movie_3" }]);');
      evalPrivateJS(cipher);
    ''');

    expect(items.length, equals(1));
    expect(items.first.title, equals('解密成功'));
    expect(items.first.url, equals('https://example.com/ok'));

    engine.dispose();
  });
}
