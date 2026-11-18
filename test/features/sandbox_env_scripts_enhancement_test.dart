import 'dart:io';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempSandboxDir;

  setUpAll(() async {
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_sandbox_env_test_');
  });

  tearDownAll(() async {
    if (await tempSandboxDir.exists()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  HikerRule createTestRule(String title) => HikerRule.fromJson({
        'title': title,
        'url': 'https://example.com',
        'find_rule': 'js:setResult([])',
      });

  group('HikerEnvDomScript 沙箱 DOM 与任务调度能力强化测试', () {
    test('1. updateItem 单参重载、findItemsByCls、deleteItemByCls 多空白分词与 hasItem', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('DOM能力测试'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          setResult([
            { title: '旧标题', url: 'hiker://empty', extra: { id: 'card_1', cls: 'group_a   hot' } },
            { title: '保留项', url: 'hiker://empty', extra: { id: 'card_2', cls: 'group_b' } },
            { title: '待删项', url: 'hiker://empty', cls: 'group_a  extra_tag' }
          ]);

          // 单参 updateItem 重载
          updateItem({ title: '新标题V2', extra: { id: 'card_1', badge: 'HD' } });

          var matchedCount = findItemsByCls('group_a').length;
          var has1 = hasItem('card_1');
          var has999 = hasItem('not_exist');

          deleteItemByCls('group_a');
          var remainingCount = getResult().length;

          setResult([
            { title: 'matched=' + matchedCount + ',has1=' + has1 + ',has999=' + has999 + ',remain=' + remainingCount, url: 'hiker://empty' }
          ]);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('matched=2,has1=true,has999=false,remain=1'));
      } finally {
        engine.dispose();
      }
    });

    test('2. batchExecute 自动递增 listenerParam.i 并支持函数任务与提前 break', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('批量执行测试'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var steps = [];
          var tasks = [
            function() { return 'A'; },
            { id: 't2', param: 'B', func: function(p) { return p; } },
            { id: 't3', param: 'C', func: function(p) { return p; } }
          ];
          batchExecute(tasks, {
            param: { i: 0, all: 3 },
            func: function(param, id, err, res) {
              steps.push(param.i + ':' + res);
              if (param.i === 2) return 'break';
            }
          });
          setResult([{ title: steps.join('|'), url: 'hiker://empty' }]);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('1:A|2:B'));
      } finally {
        engine.dispose();
      }
    });

    test('3. setError 正确上报错误条目且 emitListener 触发注册回调', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('错误与监听测试'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var received = '';
          addListener('onReady', function(v) { received = v; });
          emitListener('onReady', 'OK');
          setError('触发测试错误:' + received);
        ''');

        expect(items.length, equals(1));
        expect(items.first.title, equals('触发测试错误:OK'));
        expect(items.first.extra['isError'], isTrue);
      } finally {
        engine.dispose();
      }
    });
  });

  group('HikerEnvStorageScript 沙箱存储、白盒纯净性与运行时垫片强化测试', () {
    test('1. 零内置代码红线验证：config 初始为空白对象且无内置第三方 yiji 伪造数据', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('白盒纯净校验'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          var configKeys = Object.keys(global.config || {}).length;
          var hasBuiltinYiji = typeof global.yiji !== 'undefined';
          initConfig({ customKey: 'v1' });
          setResult([{
            title: 'keys=' + configKeys + ',yiji=' + hasBuiltinYiji + ',custom=' + global.config.customKey,
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.single.title, equals('keys=0,yiji=false,custom=v1'));
      } finally {
        engine.dispose();
      }
    });

    test('2. readFile 磁盘优先读并支持相对路径，putMyVar 严格按规则命名空间隔离', () async {
      final targetFile = EngineFileSystemBridge.resolveHikerFile(
        'rules/rel_disk_test.txt',
        ruleFilesDirectory: tempSandboxDir.path,
      )!;
      await targetFile.parent.create(recursive: true);
      await targetFile.writeAsString('FRESH_DISK_DATA');

      final engine = HikerJsEngine(
        rule: createTestRule('隔离规则A'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          // 即便内存缓存里有旧值，readFile 也应优先读取真实磁盘最新文件，并兼容相对路径
          global.__varCache['隔离规则A@rules/rel_disk_test.txt'] = 'STALE_CACHE';
          var diskRead = readFile('rules/rel_disk_test.txt');
          var exists = fileExist('rules/rel_disk_test.txt');

          putMyVar('isolated_key_xyz', 'abc123');
          var scopedHit = global.__varCache.hasOwnProperty('隔离规则A@isolated_key_xyz');
          var barePolluted = global.__varCache.hasOwnProperty('isolated_key_xyz');
          var hasIt = storage0.hasItem('isolated_key_xyz');

          setResult([{
            title: diskRead + '|exists=' + exists + '|scoped=' + scopedHit + '|bare=' + barePolluted + '|has=' + hasIt,
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.single.title, equals('FRESH_DISK_DATA|exists=true|scoped=true|bare=false|has=true'));
      } finally {
        engine.dispose();
      }
    });

    test('3. URL-Safe Base64 & atob/btoa、buildUrl 同名覆盖与 java.net.URLEncoder 垫片验证', () async {
      final engine = HikerJsEngine(
        rule: createTestRule('工具垫片测试'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'https://example.com', page: 1);
        final items = await engine.executeCode(r'''js:
          // URL-Safe 无 padding Base64 ("你好?a/b")
          var raw = '你好?a/b';
          var encoded = btoa(raw);
          var urlSafeNoPad = encoded.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
          var decoded = atob(urlSafeNoPad);

          // buildUrl 覆盖已有同名 page 参数并保留 #anchor
          var built = buildUrl('https://api.test/list?page=1&sort=hot#top', { page: 2, q: '科幻', empty: null });

          // java.net.URLEncoder / URLDecoder & UUID
          var encKw = java.net.URLEncoder.encode('海阔 规则', 'utf-8');
          var decKw = java.net.URLDecoder.decode(encKw, 'utf-8');
          var uuid = java.util.UUID.randomUUID().toString();

          setResult([{
            title: decoded + '|' + built + '|' + decKw + '|uuidLen=' + uuid.length,
            url: 'hiker://empty'
          }]);
        ''');

        expect(
          items.single.title,
          equals('你好?a/b|https://api.test/list?page=2&sort=hot&q=%E7%A7%91%E5%B9%BB#top|海阔 规则|uuidLen=36'),
        );
      } finally {
        engine.dispose();
      }
    });
  });
}
