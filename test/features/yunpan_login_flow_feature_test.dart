import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('《云盘君.简》登录账号页面跳转与 x5_webview_single 渲染闭环验证 (函数形参重复声明自动语法自愈)', () async {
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

    final targetUrl = 'hiker://page/login#noRecordHistory##noHistory#?pageTitle=登录阿里云盘';
    await engine.initSandbox(
      currentUrl: targetUrl,
      page: 1,
      input: targetUrl,
    );

    final pages = jsonDecode(jsonMap['pages'] ?? '[]');
    String? loginCode;
    for (final p in pages) {
      if (p['name'] == 'login' || p['path'] == 'login') {
        loginCode = p['rule'];
      }
    }

    expect(loginCode != null, true);

    // 执行带有 function fromAppGetToken(qr) { let qr = ... } 的原始海阔规则代码
    final items = await engine.executeCode(loginCode!);

    expect(items.length, 1);
    expect(items.first.colType, ArticleColType.x5WebviewSingle, reason: '应成功生成 x5_webview_single 网页登录组件');
    expect(items.first.url?.contains('aliyundrive.com') ?? false, true, reason: '目标 URL 必须是阿里云盘登录地址');
    expect(items.first.extra['js'] != null, true, reason: '必须包含 token 轮询提取 extra.js');

    engine.dispose();
  });

  test('《云盘君.简》APP授权登录模式 (index=-1) 基础渲染与 openAppIntent 兼容垫片验证', () async {
    final file = File('test/yunpan_dump.json');
    if (!file.existsSync()) return;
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

    final targetUrl = 'hiker://page/login#noRefresh##noRecordHistory##noHistory#?index=-1&pageTitle=登录阿里云盘';
    await engine.initSandbox(
      currentUrl: targetUrl,
      page: 1,
      input: targetUrl,
    );

    final pages = jsonDecode(jsonMap['pages'] ?? '[]');
    String? loginCode;
    for (final p in pages) {
      if (p['name'] == 'login' || p['path'] == 'login') {
        loginCode = p['rule'];
      }
    }

    expect(loginCode != null, true);

    final items = await engine.executeCode(loginCode!);

    // index=-1 时，海阔规则应渲染出“等待授权...”卡片，且绝不因 openAppIntent 未定义而闪退
    expect(items.isNotEmpty, true);
    expect(items.first.title.contains('等待授权'), true, reason: '必须成功渲染“等待授权”卡片');

    engine.dispose();
  });
}
