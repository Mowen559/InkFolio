import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('《云盘君.简》点击“登录阿里账号”触发 loginMode 返回 select 交互协议验证', () async {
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
    await engine.initSandbox(
      currentUrl: 'hiker://page/sou',
      page: 1,
      input: '登录阿里账号',
    );

    // 模拟在云简设置中点击“登录阿里账号”执行的代码：$.require("loginMode")
    final items = await engine.executeCode('js:\$.require("loginMode");');

    print('executeCode returned items count: ${items.length}');
    if (items.isNotEmpty) {
      print('First item title: "${items.first.title}", url: "${items.first.url}"');
    }

    expect(items.isNotEmpty, isTrue, reason: r'执行 $.require("loginMode") 必须返回非空 items 包含 select 协议指令');
    final targetUrl = items.first.url ?? '';
    expect(targetUrl.startsWith('select://'), isTrue, reason: '返回的 URL 必须以 select:// 开头');

    final action = HikerActionParser.parseScriptAction(targetUrl);
    expect(action != null, isTrue, reason: '必须被成功解析为 HikerScriptAction');
    expect(action!.marker, 'select');

    // 验证弹窗选项提取
    final options = targetUrl.split('?')[1].split('@')[0];
    final decodedOptions = Uri.decodeComponent(options).split(',');
    expect(decodedOptions, containsAll(['APP授权登录', '网页登录①', '网页登录②', 'TOKEN登录']));

    // 验证选择“网页登录①”的回调行为 (使用独立的动作沙箱模拟真实调度链路)
    final web1Engine = HikerJsEngine(rule: rule);
    await web1Engine.initSandbox(currentUrl: 'hiker://page/sou', page: 1, input: '网页登录①');
    final web1Result = await web1Engine.executeCode('js:${action.code}');
    expect(web1Result.isNotEmpty, isTrue);
    expect(web1Result.first.url, contains('hiker://page/login'));
    expect(web1Result.first.url, contains('pageTitle=登录阿里云盘'));
    web1Engine.dispose();

    // 验证选择“网页登录②”的回调行为
    final web2Engine = HikerJsEngine(rule: rule);
    await web2Engine.initSandbox(currentUrl: 'hiker://page/sou', page: 1, input: '网页登录②');
    final web2Result = await web2Engine.executeCode('js:${action.code}');
    expect(web2Result.isNotEmpty, isTrue);
    expect(web2Result.first.url, contains('hiker://page/login'));
    expect(web2Result.first.url, contains('index=0'));
    web2Engine.dispose();

    // 验证选择“APP授权登录”的回调行为
    final appEngine = HikerJsEngine(rule: rule);
    await appEngine.initSandbox(currentUrl: 'hiker://page/sou', page: 1, input: 'APP授权登录');
    final appResult = await appEngine.executeCode('js:${action.code}');
    expect(appResult.isNotEmpty, isTrue);
    expect(appResult.first.url, contains('hiker://page/login'));
    expect(appResult.first.url, contains('index=-1'));
    appEngine.dispose();

    // 验证选择“TOKEN登录”的回调行为 (返回二级 input:// 交互协议)
    final tokenEngine = HikerJsEngine(rule: rule);
    await tokenEngine.initSandbox(currentUrl: 'hiker://page/sou', page: 1, input: 'TOKEN登录');
    final tokenResult = await tokenEngine.executeCode('js:${action.code}');
    expect(tokenResult.isNotEmpty, isTrue);
    expect(tokenResult.first.url, startsWith('input://'));
    final tokenAction = HikerActionParser.parseScriptAction(tokenResult.first.url!);
    expect(tokenAction != null, isTrue);
    expect(tokenAction!.marker, 'input');
    tokenEngine.dispose();

    engine.dispose();
  });
}
