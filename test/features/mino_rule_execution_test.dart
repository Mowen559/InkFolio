import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('Execute real MINO rule and verify full page elements with top nav, categories and banner', () async {
    final dbPath = r'D:\deepcloud\deepcloud\deepcloud-client\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    final db = await openDatabase(dbPath);
    final rows = await db.query('hk_rules', where: 'title LIKE ?', whereArgs: ['%MINO%']);
    expect(rows, isNotEmpty);
    final minoMap = rows.first;
    final minoRule = HikerRule.fromMap(minoMap);

    // Clear stale dirty cache
    HikerStorageBridge.clearMyVar(key: 'groups', ruleTitle: 'MINO');
    HikerStorageBridge.clearMyVar(key: 'MINO@groups');

    final engine = HikerJsEngine(rule: minoRule);
    await engine.initSandbox(currentUrl: minoRule.url, page: 1);

    print('Starting executeHome for real MINO rule...');
    var items = await engine.executeHome();
    if (items.length == 1 && items.first.title.contains('无响应')) {
      print('Network jitter, retrying once...');
      await Future.delayed(const Duration(milliseconds: 500));
      items = await engine.executeHome();
    }

    print('MINO execution finished! Total rendered items count: ${items.length}');
    for (var i = 0; i < (items.length > 25 ? 25 : items.length); i++) {
      print('Item [$i]: title="${items[i].title}", desc="${items[i].desc}", col_type="${items[i].colType}"');
    }

    // 断言校验
    expect(items.length, greaterThanOrEqualTo(10));
    // 检查第 1-3 项为顶部导航
    expect(items[0].title.contains('首页'), isTrue);
    expect(items[1].title.contains('分类'), isTrue);
    expect(items[2].title.contains('排行榜'), isTrue);
    // 检查热门分类
    expect(items.any((it) => it.title.contains('热门分类')), isTrue);
    // 检查频道按钮（推荐、剧集等）
    expect(items.any((it) => it.title.contains('推荐')), isTrue);
    expect(items.any((it) => it.title.contains('剧集')), isTrue);
    // 检查电影/电视剧列表组件
    expect(items.any((it) => it.colType == ArticleColType.movie2), isTrue);
    // 检查最近热播电影/电视剧内容
    expect(items.any((it) => it.title.contains('最近热播')), isTrue);

    // 验证 window0 官方兼容对象已就绪 (对齐 MINO 二级页面与选集 lazyRule 凭证解密)
    final w0Test = engine.jsRuntime.evaluate('''
      (function() {
        var enc = window0.btoa('DeepCloud');
        var dec = window0.atob(enc);
        var href = window0.location.href;
        var ticket = window0.btoa(JSON.stringify({ data: { parse_api: '/api/v1/parse', url: '?id=123' } }));
        var parseres = JSON.parse(window0.atob(ticket)).data;
        return JSON.stringify({
          dec: dec,
          href: href,
          parseApi: parseres.parse_api
        });
      })()
    ''');
    expect(w0Test.isError, isFalse);
    expect(w0Test.stringResult.contains('DeepCloud'), isTrue);
    expect(w0Test.stringResult.contains('/api/v1/parse'), isTrue);

    engine.dispose();
    await db.close();
  });

  test('MINO EC client_pub test', () async {
    final dbPath = r'D:\deepcloud\deepcloud\deepcloud-client\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    final db = await openDatabase(dbPath);
    final rows = await db.query('hk_rules', where: 'title LIKE ?', whereArgs: ['%MINO%']);
    final minoRule = HikerRule.fromMap(rows.first);

    final engine = HikerJsEngine(rule: minoRule);
    await engine.initSandbox(currentUrl: minoRule.url, page: 1);

    final ret = engine.jsRuntime.evaluate('''
      (function() {
        try {
          var hsJson = request('hiker://page/hs');
          var hsRule = JSON.parse(hsJson).rule;
          eval(hsRule);
          var kp = generateEcdhKeyPair();
          var pubObj = kp.getPublic();
          var w = pubObj.getW();
          var x = w.getAffineX().toByteArray();
          var y = w.getAffineY().toByteArray();
          function to32(bytes) {
              var out = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE, 32);
              if (bytes.length >= 32) java.lang.System.arraycopy(bytes, bytes.length - 32, out, 0, 32);
              else java.lang.System.arraycopy(bytes, 0, out, 32 - bytes.length, bytes.length);
              return out;
          }
          var point = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE, 65);
          point[0] = 4;
          java.lang.System.arraycopy(to32(x), 0, point, 1, 32);
          java.lang.System.arraycopy(to32(y), 0, point, 33, 32);
          var s = minoForceInit();
          var group = minoRequest("/api/v1/channel/groups");
          return "groups_json=" + JSON.stringify(group);
        } catch (e) {
          return "init error: " + e + "\\n" + (e.stack || '');
        }
      })()
    ''');
    print('MINO FORCE INIT RET: ' + ret.stringResult);
    expect(ret.isError, isFalse);
    expect(ret.stringResult.contains('channels'), isTrue);

    engine.dispose();
    await db.close();
  });

  test('MINO erji lazy rule ticket decoding test via window0.atob', () async {
    final dbPath = r'D:\deepcloud\deepcloud\deepcloud-client\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';
    final db = await openDatabase(dbPath);
    final rows = await db.query('hk_rules', where: 'title LIKE ?', whereArgs: ['%MINO%']);
    final minoRule = HikerRule.fromMap(rows.first);

    final engine = HikerJsEngine(rule: minoRule);
    await engine.initSandbox(currentUrl: minoRule.url, page: 1);

    // 模拟真实选集 lazyRule 执行：通过 window0.atob 解码 token ticket
    final testTicket = 'eyJkYXRhIjp7InBhcnNlX2FwaSI6Ii9hcGkvdjEvcGxheSIsInVybCI6Ij9pZD05OTk5In19.signature';
    final evalRet = engine.jsRuntime.evaluate('''
      (function() {
        var inputTicket = "$testTicket";
        var ticket = inputTicket.split(".")[0];
        var parseres = JSON.parse(window0.atob(ticket)).data;
        return parseres.parse_api + parseres.url;
      })()
    ''');
    expect(evalRet.isError, isFalse);
    expect(evalRet.stringResult, equals('/api/v1/play?id=9999'));

    engine.dispose();
    await db.close();
  });
}
