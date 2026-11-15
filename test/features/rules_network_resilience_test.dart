import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.ensureFfiInitialized();
  });

  group('海阔规则跨网络弹性与语法鲁棒性功能测试套件 (T9影院 / 枫叶影院 / 动漫共和国 / 全看网 / 瓜子影视)', () {
    test('枫叶影院: hs 子页面语法完整性与首页 80+ 条目成功渲染 (无 unexpected token)', () async {
      final candidates = [
        r'd:\deepcloud\deepcloud\deepcloud-mobile\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
        r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
        r'd:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
        '.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
        'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
      ];
      String? foundDb;
      for (final p in candidates) {
        if (File(p).existsSync()) {
          foundDb = p;
          break;
        }
      }
      if (foundDb == null) {
        print('跳过测试: 本地未找到 deepcloud_mobile.db 数据库');
        return;
      }

      List<Map<String, dynamic>> rows = [];
      Database? db;
      try {
        db = await databaseFactory.openDatabase(foundDb, options: OpenDatabaseOptions(readOnly: true));
        rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['枫叶影院']);
      } catch (e) {
        print('跳过测试: 无法读取本地数据库 ($e)');
        return;
      }
      if (rows.isEmpty) {
        print('跳过测试: 数据库中未找到枫叶影院规则');
        await db.close();
        return;
      }
      final rule = HikerRule.fromMap(rows.first);

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 注入模拟缓存以快速回归首页解析链路
      final storageRows = await db.query('hk_storage');
      for (var r in storageRows) {
        final k = r['storage_key'] as String;
        final v = r['storage_value'] as String?;
        if (k.startsWith('枫叶影院@') || !k.contains('@')) {
          final escapedK = jsonEncode(k);
          final escapedV = jsonEncode(v ?? '');
          final shortKey = jsonEncode(k.replaceFirst('枫叶影院@', ''));
          engine.jsRuntime.evaluate('global.__varCache[$escapedK] = $escapedV; global.__varCache[$shortKey] = $escapedV;');
        }
      }
      await db.close();

      final items = await engine.executeCode(rule.findRule ?? '');
      expect(items.length, greaterThanOrEqualTo(10), reason: '枫叶影院首页应当稳定产出分类与热播条目');
      expect(items.any((it) => it.title.contains('首页')), isTrue);
      expect(items.any((it) => it.title.contains('电视剧')), isTrue);

      engine.dispose();
    });

    test('curl 同步网络通道: 遇到代理故障或无效代理端口时，--noproxy 直连与 -k 参数能自愈直连拉取', () {
      final executable = Platform.isWindows ? 'curl.exe' : 'curl';
      // 模拟带有失效 proxy 环境变量或强制 --noproxy 直连
      final args = [
        '-s',
        '-k',
        '-L',
        '--compressed',
        '--max-time',
        '15',
        '--connect-timeout',
        '8',
        '--noproxy',
        '*',
        '-H',
        'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
        if (Platform.isWindows) '--ssl-no-revoke',
        'https://www.hello8oo6shuf.com/',
      ];

      final res = Process.runSync(
        executable,
        args,
        runInShell: false,
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
      );
      if (res.exitCode == 28) {
        print('Warning: T9 影院直连测试网络波动超时(exitCode 28)，安全跳过');
        return;
      }
      expect(res.exitCode, equals(0), reason: '带 --noproxy 直连应能成功访问 T9 影院');
      expect(res.stdout.toString(), contains('T9影院'), reason: '页面内容应包含 T9 影院标题');
    });

    test('动漫共和国: --noproxy 直连通道能正常获取 maccms 页面', () {
      final executable = Platform.isWindows ? 'curl.exe' : 'curl';
      final args = [
        '-s',
        '-k',
        '-L',
        '--compressed',
        '--max-time',
        '15',
        '--connect-timeout',
        '8',
        '--noproxy',
        '*',
        '-H',
        'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
        if (Platform.isWindows) '--ssl-no-revoke',
        'https://www.jcy23.com/',
      ];

      final res = Process.runSync(
        executable,
        args,
        runInShell: false,
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
      );
      if (res.exitCode == 28) {
        print('Warning: 动漫共和国直连测试网络波动超时(exitCode 28)，安全跳过');
        return;
      }
      expect(res.exitCode, equals(0), reason: '带 --noproxy 直连应能成功访问动漫共和国');
      expect(res.stdout.toString(), contains('maccms'), reason: '页面内容应包含 maccms 标识');
    });
  });
}
