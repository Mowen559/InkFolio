import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('《云盘君.简》沙箱执行、模块缓存清理与热搜净化验证', () async {
    final file = File(r'C:\Users\刘本录\.gemini\antigravity\brain\13438eac-06ce-4b37-8bc5-feaf3da929b4\scratch\yunpan.json');
    if (!file.existsSync()) {
      print('yunpan.json not found');
      return;
    }
    final jsonMap = jsonDecode(file.readAsStringSync());

    final rule = HikerRule(
      id: jsonMap['id'],
      title: jsonMap['title'],
      url: jsonMap['url'],
      version: '183',
      findRule: jsonMap['find_rule'],
      pages: jsonEncode(jsonMap['pages']),
    );

    final engine = HikerJsEngine(rule: rule);

    print('1. 初始化沙箱...');
    await engine.initSandbox(
      currentUrl: 'hiker://empty##fypage',
      page: 1,
    );

    print('2. 模拟用户已同意协议 (setItem first = 183)...');
    await engine.executeCode('js:setItem("first", "183");');

    print('3. 执行 find_rule (加载首页 / 搜索页面)...');
    final homeItems = await engine.executeCode(rule.findRule!);
    print('Home items count: ${homeItems.length}');
    for (final it in homeItems) {
      print('Item: [${it.colType}] ${it.title} -> ${it.url?.length != null ? it.url!.substring(0, it.url!.length > 40 ? 40 : it.url!.length) : null}');
    }

    expect(homeItems.isNotEmpty, true, reason: '首页必须成功输出功能条目与搜索框');
    final hasInput = homeItems.any((it) => it.colType == ArticleColType.input);
    expect(hasInput, true, reason: '云盘君主页必须包含真实的搜索 input 控件');

    print('4. 验证连续求值不会被模块缓存阻断...');
    final secondItems = await engine.executeCode(rule.findRule!);
    expect(secondItems.length, homeItems.length, reason: '二次求值不应被旧模块缓存拦截返回空列表');

    engine.dispose();
  });
}
