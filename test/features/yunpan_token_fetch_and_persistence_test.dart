import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('《云盘君.简》Token 文件写入与 fetch 读取全链路验证', () async {
    final file = File('test/yunpan_dump.json');
    expect(file.existsSync(), isTrue, reason: 'yunpan_dump.json 必须存在');
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'].toString(),
      title: jsonMap['title'],
      url: jsonMap['url'] ?? 'hiker://empty',
      version: jsonMap['version']?.toString() ?? '1',
      findRule: jsonMap['find_rule'],
      preRule: jsonMap['pre_rule'],
      pages: jsonMap['pages'],
    );

    final engine = HikerJsEngine(rule: rule);
    addTearDown(() => engine.dispose());

    final tokenPath = 'hiker://files/rules/LoyDgIk/aliToken.json';
    final mockToken = {
      'role': 'user',
      'status': 'enabled',
      'user_id': 'mobile_test_user_888',
      'refresh_token': 'test_refresh_token_xyz_999'
    };

    // 1. 模拟写入 token 到移动端沙箱路径
    final targetDir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files${Platform.pathSeparator}rules${Platform.pathSeparator}LoyDgIk');
    targetDir.createSync(recursive: true);
    final targetFile = File('${targetDir.path}${Platform.pathSeparator}aliToken.json');
    targetFile.writeAsStringSync(jsonEncode(mockToken));

    // 2. 模拟沙箱中通过 fetch(tokenPath) 提取
    await engine.initSandbox(currentUrl: 'hiker://page/sou', page: 1);
    final code = '''
      let raw = fetch("$tokenPath");
      let parsed = JSON.parse(raw);
      setResult([{
        title: parsed.user_id,
        url: parsed.refresh_token,
        col_type: "text_1"
      }]);
    ''';

    final res = await engine.executeCode(code);
    expect(res, isNotNull);
    expect(res.isNotEmpty, isTrue);
    expect(res.first.title, equals('mobile_test_user_888'));
    expect(res.first.url, equals('test_refresh_token_xyz_999'));
  });
}
