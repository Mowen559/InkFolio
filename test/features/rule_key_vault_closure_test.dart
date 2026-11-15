import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/market/rule_key_vault_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('RuleKeyVaultService 运行时与 JS 沙箱端云闭环验证 (getSecret 与 evalPrivateJS 动态接入)', () async {
    // 1. 测试基础密钥库数据结构与服务凭据获取
    final vault = RuleKeyVaultService.instance;
    expect(vault.evalPrivateKeys.contains('hk6666666109'), isTrue);
    expect(vault.evalPrivateKeys.contains('csdown'), isTrue);

    // 2. 初始化沙箱
    final rule = HikerRule(
      id: 'test_vault_rule',
      title: '动漫共和国测试',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    // 3. 在 JS 沙箱中调用 $.getSecret 与 global.getSecret
    final items = await engine.executeCode('''
      js:
      var secret = \$.getSecret('dmghg');
      // 如果远端未连接，则兜底检查 getSecret 函数本身是否注册并返回 object
      var hasSecretFunc = (typeof \$.getSecret === 'function' && typeof global.getSecret === 'function');
      var typeCheck = (typeof secret === 'object');
      
      // 测试动态密钥解密
      var cipher = aesEncode('csdown', 'setResult([{ title: "动态密钥解密成功", url: "https://dmghg.test", col_type: "movie_3" }]);');
      evalPrivateJS(cipher);
    ''');

    expect(items.length, equals(1));
    expect(items.first.title, equals('动态密钥解密成功'));
    expect(items.first.url, equals('https://dmghg.test'));

    engine.dispose();
  });
}
