import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('《鱼安影视》沙箱首屏执行测试', () async {
    final resp = await AppHttpClient.instance.dio.get('https://www.yuanys.com/');
    print('Direct Dio get status: ${resp.statusCode}, len: ${resp.data?.toString().length}');

    final file = File(r'C:\Users\刘本录\.gemini\antigravity\brain\13438eac-06ce-4b37-8bc5-feaf3da929b4\scratch\yuan.json');
    if (!file.existsSync()) {
      print('yuan.json not found');
      return;
    }
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'],
      title: jsonMap['title'],
      url: jsonMap['url'],
      findRule: jsonMap['find_rule'],
      pages: jsonEncode(jsonMap['pages']),
    );

    final engine = HikerJsEngine(rule: rule);

    print('Init Sandbox for 鱼安影视...');
    await engine.initSandbox(
      currentUrl: 'https://www.yuanys.com/',
      page: 1,
    );

    print('Executing find_rule...');
    final items = await engine.executeCode(rule.findRule!);
    print('Executed, items count: ${items.length}');
    for (final it in items) {
      if (it.title.contains('嫁金钗')) {
        print('Found 嫁金钗: [${it.colType}] ${it.title} -> ${it.url}');
      }
    }
    engine.dispose();
  });

  test('《鱼安影视》嫁金钗 er 子页面执行测试', () async {
    final file = File(r'C:\Users\刘本录\.gemini\antigravity\brain\13438eac-06ce-4b37-8bc5-feaf3da929b4\scratch\yuan.json');
    if (!file.existsSync()) return;
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'],
      title: jsonMap['title'],
      url: jsonMap['url'],
      findRule: jsonMap['find_rule'],
      pages: jsonEncode(jsonMap['pages']),
    );

    final erPageUrl = 'hiker://page/er?u=aHR0cHM6Ly93d3cueXVhbnlzLmNvbS9odG1sLzUwODg3My5odG1s';
    final engine = HikerJsEngine(rule: rule);

    print('Init Sandbox for er page: $erPageUrl');
    await engine.initSandbox(
      currentUrl: erPageUrl,
      page: 1,
    );

    final erRule = 'js:var C=\$.require("hiker://page/cfg"),E=\$.require("hiker://page/eng");E.er(C);';
    print('Executing er subpage rule: $erRule');
    final items = await engine.executeCode(erRule);
    print('er subpage executed! Items count: ${items.length}');
    for (final it in items) {
      print('ER Item: [${it.colType}] ${it.title} -> ${it.url}');
    }

    engine.dispose();
  });

  test('《鱼安影视》嫁金钗第 1 集 @lazyRule 求值测试', () async {
    final file = File(r'C:\Users\刘本录\.gemini\antigravity\brain\13438eac-06ce-4b37-8bc5-feaf3da929b4\scratch\yuan.json');
    if (!file.existsSync()) return;
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'],
      title: jsonMap['title'],
      url: jsonMap['url'],
      findRule: jsonMap['find_rule'],
      pages: jsonEncode(jsonMap['pages']),
    );

    final episodeUrl = '@lazyRule=.js:(function (eu, pu) { var E = \$.require("hiker://page/eng"), C = E.cfgNow(); return E.play(C, eu, pu); })("https://www.yuanys.com/play/508873-4-1.html", "https://www.yuanys.com/html/508873.html")';
    final scriptAction = HikerActionParser.parseScriptAction(episodeUrl);
    expect(scriptAction, isNotNull);
    expect(scriptAction!.marker, equals('lazyRule'));

    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(
      currentUrl: 'https://www.yuanys.com/html/508873.html',
      page: 1,
    );

    final playResult = await engine.executeCode('js:${scriptAction.code}');
    print('PlayResult items: ${playResult.length}');
    for (final it in playResult) {
      print('Play item: ${it.title} -> ${it.url}');
    }
    engine.dispose();
  });
}
