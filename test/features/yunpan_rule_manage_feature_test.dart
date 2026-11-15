import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('《云盘君.简》规则管理二级页面执行验证 (QuickJS 原生 Array.prototype.at 与现代垫片闭环)', () async {
    final file = File('test/yunpan_dump.json');
    if (!file.existsSync()) {
      return;
    }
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
      currentUrl: 'hiker://page/ruleManage',
      page: 1,
    );

    final pages = jsonDecode(jsonMap['pages'] ?? '[]');
    String? ruleManageCode;
    for (final p in pages) {
      if (p['name'] == 'ruleManage' || p['path'] == 'ruleManage') {
        ruleManageCode = p['rule'];
      }
    }

    expect(ruleManageCode != null, true);
    final items = await engine.executeCode(ruleManageCode!);

    expect(items.length >= 20, true, reason: '应该输出新增、分享、重置、清空以及规则列表等多个管理项');
    expect(items.any((it) => it.title == '新增'), true, reason: '必须包含新增按钮');
    expect(items.any((it) => it.title?.contains('规则列表') ?? false), true, reason: '必须包含规则列表计数项');

    engine.dispose();
  });
}
