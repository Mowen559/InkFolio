import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'dart:convert';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('验证 request("hiker://page/hanshu") 在 JS 沙箱中能正确读取子页面定义', () async {
    final testRule = HikerRule(
      id: 'test_rule_page',
      title: '测试页面规则',
      author: 'DeepCloud',
      version: '1',
      url: 'https://example.com',
      colType: 'movie_1',
      pages: jsonEncode([
        {
          'name': 'hanshu',
          'path': 'hanshu',
          'rule': 'var result = "hanshu_code_ok"; result;',
        }
      ]),
    );

    final engine = HikerJsEngine(rule: testRule);
    await engine.initSandbox(currentUrl: 'https://example.com', page: 1);

    // 1. 测试 request("hiker://page/hanshu") 能成功返回 JSON
    final rawRes = await engine.evaluateRaw('request("hiker://page/hanshu")');
    expect(rawRes, isNotNull);
    final decoded = jsonDecode(rawRes!) as Map;
    expect(decoded['path'], 'hanshu');
    expect(decoded['rule'], contains('hanshu_code_ok'));

    // 2. 测试典型海阔规则写法: eval(JSON.parse(request("hiker://page/hanshu")).rule)
    final evalRes = await engine.evaluateRaw('eval(JSON.parse(request("hiker://page/hanshu")).rule);');
    expect(evalRes, 'hanshu_code_ok');

    engine.dispose();
  });

  test('executeHome 中 eval(JSON.parse(request("hiker://page/hotVideo")).rule) 含 let 与 NBSP 能正常 push 到 d', () async {
    final testRule = HikerRule(
      id: 'test_rule_eval_push',
      title: '测试eval子页',
      author: 'DeepCloud',
      version: '1',
      url: 'hiker://empty##fypage',
      colType: 'movie_1_vertical_pic',
      findRule: '''js:
var d = [];
d.push({ title: 'header', col_type: 'avatar' });
d.push({ col_type: 'blank_block' });
eval(JSON.parse(request('hiker://page/hotVideo')).rule);
setResult(d);
''',
      pages: jsonEncode([
        {
          'path': 'hotVideo',
          'rule': 'let\u00A0res = { list: [{ title: "v1" }, { title: "v2" }] };\nres.list.forEach(item => {\n\u00A0\u00A0d.push({ title: item.title, col_type: "movie_2" });\n});',
        }
      ]),
    );

    final engine = HikerJsEngine(rule: testRule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);
    final items = await engine.executeHome();
    expect(items.length, 4);
    expect(items[2].title, 'v1');
    engine.dispose();
  });

  test(r'缺失 hiker://page/ 子页面时 $.require 应抛错以便规则 try/catch 降级', () async {
    final testRule = HikerRule(
      id: 'test_rule_missing_subpage_fallback',
      title: '测试缺失子页降级',
      author: 'DeepCloud',
      version: '1',
      url: 'hiker://empty##fypage',
      colType: 'movie_1',
      findRule: '''js:
var d = [];
function cfgNow() {
  try { return \$.require('hiker://page/nonexistent_lib').libC(); } catch (e) {}
  return \$.require('hiker://page/cfg');
}
var cfg = cfgNow();
d.push({ title: cfg.host || 'missing', url: 'hiker://empty' });
setResult(d);
''',
      pages: jsonEncode([
        {
          'path': 'cfg',
          'rule': 'js:\$.exports = { host: "https://example.invalid" };',
        }
      ]),
    );

    final engine = HikerJsEngine(rule: testRule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);
    final items = await engine.executeHome();
    expect(items.length, 1);
    expect(items.first.title, 'https://example.invalid');
    engine.dispose();
  });
}
