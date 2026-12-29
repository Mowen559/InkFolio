import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('温热 Isolate 复用池变量差量同步、代际围栏与配置覆盖回归测试', () {
    late Directory tempRoot;
    String? prevPersistentRoot;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('dc_warm_sync_');
      prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
      EngineFileSystemBridge.setPersistentRootDirectory(
        '${tempRoot.path}${Platform.pathSeparator}sandbox',
      );
      HikerStorageBridge.clearMemoryCache();
      HikerIsolateWarmPool.instance.clear();
      await AppDatabase.instance.clearVarsByPrefix('MultiSourceApp@');
      await AppDatabase.instance.clearVar('active_source_cache');
      await AppDatabase.instance.clearVar('revert_key');
      await AppDatabase.instance.clearVar('__rule_config__:MultiSourceApp');
    });

    tearDown(() {
      HikerIsolateWarmPool.instance.clear();
      HikerStorageBridge.clearMemoryCache();
      EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    HikerRule buildMultiSourceRule() => HikerRule(
          id: 'warm_sync_multi_source_rule',
          title: 'MultiSourceApp',
          url: 'hiker://empty',
          findRule: r'''js:
            var cached = storage0.getMyVar('active_source_cache') || {};
            if (!cached.name) {
              var diskRaw = readFile('hiker://files/rules/test/active_source.json');
              var active = diskRaw ? JSON.parse(diskRaw) : { name: 'SourceA' };
              cached = active;
              storage0.putMyVar('active_source_cache', cached);
            }
            setResult([{ title: cached.name, url: 'hiker://empty' }]);
          ''',
        );

    test('跨 Worker 连续三次切源（A写缓存 -> B清缓存并改磁盘 -> A温热复用）不再命中陈旧缓存', () async {
      final rule = buildMultiSourceRule();
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      Future<void> switchViaConcurrentWorker(HikerIsolateRunner heldHomeRunner, String nextName) async {
        final actionRunner = HikerIsolateRunner.acquire(
          rule: rule,
          ruleFilesDirectory: sandboxDir,
        );
        try {
          await actionRunner.initSandbox(currentUrl: 'hiker://empty', page: 1);
          await actionRunner.executeCode('''js:
            var keys = listMyVarKeys();
            for (var i = 0; i < keys.length; i++) {
              clearMyVar(keys[i]);
            }
            writeFile('hiker://files/rules/test/active_source.json', JSON.stringify({ name: '$nextName' }));
            setResult([]);
          ''', fromAction: true);
          await HikerIsolateRunner.drainStorageWrites();
        } finally {
          actionRunner.recycleOrDispose();
        }
        // 保持与 HomePage._executeCurrentRule 一致的回收顺序：先回收首页旧引擎，再 LIFO 复用同一 Worker
        heldHomeRunner.recycleOrDispose();
      }

      // 初始冷启渲染 SourceA（Worker A 自己写入 storage0.putMyVar）
      var homeRunner = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await homeRunner.initSandbox(currentUrl: 'hiker://empty', page: 1);
      var items = await homeRunner.executeHome();
      await HikerIsolateRunner.drainStorageWrites();
      expect(items.single.title, equals('SourceA'));

      // 连续切换 SourceB -> SourceC -> SourceD（均复用 Worker A，不调用 invalidateRulePool）
      for (final nextSource in ['SourceB', 'SourceC', 'SourceD']) {
        await switchViaConcurrentWorker(homeRunner, nextSource);
        homeRunner = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
        await homeRunner.initSandbox(currentUrl: 'hiker://empty', page: 1);
        items = await homeRunner.executeHome();
        await HikerIsolateRunner.drainStorageWrites();
        expect(items.single.title, equals(nextSource));
      }
      homeRunner.dispose();
    });

    test('Worker A 改写变量 V1->V2 后被 Worker B 还原为 V1，Worker A 温热复用必须读到 V1', () async {
      final rule = HikerRule(
        id: 'warm_sync_revert_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        findRule: 'js:setResult([{ title: getMyVar("revert_key", ""), url: "hiker://empty" }]);',
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;
      await HikerIsolateRunner.enqueueVarWrite('MultiSourceApp@revert_key', 'V1', rule.title);
      await HikerIsolateRunner.drainStorageWrites();

      final workerA = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await workerA.initSandbox(currentUrl: 'hiker://empty', page: 1);
      await workerA.executeCode('js:putMyVar("revert_key", "V2"); setResult([]);');
      await HikerIsolateRunner.drainStorageWrites();

      // Worker B 在 Worker A 仍被持有期间将变量还原回 V1
      final workerB = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await workerB.initSandbox(currentUrl: 'hiker://empty', page: 1);
      await workerB.executeCode('js:putMyVar("revert_key", "V1"); setResult([]);');
      await HikerIsolateRunner.drainStorageWrites();
      workerB.recycleOrDispose();

      // 回收 Worker A 并立刻 LIFO 复用 Worker A
      workerA.recycleOrDispose();
      final reusedA = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      try {
        await reusedA.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final res = await reusedA.executeHome();
        expect(res.single.title, equals('V1'));
      } finally {
        reusedA.dispose();
      }
    });

    test('putMyVar 不写 DB；clearMyVar 同时清除内存与历史泄漏 SQLite 键', () async {
      final rule = HikerRule(
        id: 'warm_sync_mem_var_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      await AppDatabase.instance.putVar('MultiSourceApp@url', 'https://legacy.example/search');
      HikerStorageBridge.updateVarMemoryCache('url', 'https://legacy.example/search', rule.title);

      final runner = HikerIsolateRunner.acquire(rule: rule);
      final dbCallbacks = <String>[];
      runner.onVarChanged = (k, v) {
        dbCallbacks.add(k);
        AppDatabase.instance.putVar(k, v);
      };
      try {
        await runner.initSandbox(currentUrl: 'hiker://empty', page: 1);
        await runner.executeCode('js:putMyVar("url", "https://new.example/search"); setResult([]);');
        await HikerIsolateRunner.drainStorageWrites();
        expect(HikerStorageBridge.getMyVar('url', '', rule.title), 'https://new.example/search');
        expect(dbCallbacks, isEmpty);
        expect(await AppDatabase.instance.getVar('MultiSourceApp@url'), 'https://legacy.example/search');

        await runner.executeCode('js:clearMyVar("url"); setResult([]);');
        await HikerIsolateRunner.drainStorageWrites();
        expect(HikerStorageBridge.getMyVar('url', 'MISSING', rule.title), 'MISSING');
        expect(await AppDatabase.instance.getVar('MultiSourceApp@url'), isNull);
        expect(await AppDatabase.instance.getVar('url'), isNull);
      } finally {
        runner.dispose();
        await AppDatabase.instance.clearVarsByPrefix('MultiSourceApp@');
      }
    });

    test('invalidateRulePool 代际围栏可阻止失效前在途 Worker 被误回收进池', () async {
      final rule = HikerRule(
        id: 'warm_sync_gen_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        findRule: 'js:setResult([{ title: String(global.__heapMarker || "CLEAN"), url: "hiker://empty" }]);',
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      final inFlight = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await inFlight.initSandbox(currentUrl: 'hiker://empty', page: 1);
      await inFlight.executeCode('js:global.__heapMarker = "STALE_GM"; setResult([]);');

      // 在 Worker 仍被页面持有期间触发规则池失效（模拟切源回调）
      HikerIsolateRunner.invalidateRulePool(rule.title);

      // 在途 Worker 回收时应因代际过期被直接销毁，而非进入空闲队列
      inFlight.recycleOrDispose();
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(0));

      final fresh = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      try {
        await fresh.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final res = await fresh.executeHome();
        expect(res.single.title, equals('CLEAN'));
      } finally {
        fresh.dispose();
      }
    });

    test('温热复用时最新持久化 config 覆盖旧 global.config 键值', () async {
      final rule = HikerRule(
        id: 'warm_sync_cfg_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        findRule: 'js:setResult([{ title: String((config && config.endpoint) || ""), url: "hiker://empty" }]);',
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      final first = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await first.initSandbox(currentUrl: 'hiker://empty', page: 1);
      await first.executeCode('js:initConfig({ endpoint: "v1" }); setResult([]);');
      await HikerIsolateRunner.drainStorageWrites();
      first.recycleOrDispose();
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));

      // 宿主持久化配置更新为 v2
      await AppDatabase.instance.saveRuleConfig(rule.title, {'endpoint': 'v2'});

      final warm = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      try {
        await warm.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final res = await warm.executeHome();
        expect(res.single.title, equals('v2'));
      } finally {
        warm.dispose();
      }
    });

    test('search 作用域与 default 池隔离且温热复用前清空 globalThis 自定义全局属性', () async {
      final rule = HikerRule(
        id: 'warm_search_scope_rule',
        title: 'SearchScopeApp',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
        searchFind: 'js:var leaked = String(globalThis.__searchLeakedVar || "clean"); globalThis.__searchLeakedVar = "dirty"; setResult([{ title: leaked, url: "hiker://empty" }]);',
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      final defaultSig = HikerIsolateWarmPool.computeSignature(rule, sandboxDir);
      final searchSig = HikerIsolateWarmPool.computeSignature(rule, sandboxDir, poolScope: 'search');
      expect(searchSig, isNot(equals(defaultSig)));

      final search1 = HikerIsolateRunner.acquire(
        rule: rule,
        ruleFilesDirectory: sandboxDir,
        poolScope: 'search',
      );
      await search1.initSandbox(myType: 'search', currentUrl: 'hiker://empty', page: 1, keyword: 'abc');
      final res1 = await search1.executeCode(rule.searchFind!);
      expect(res1.single.title, equals('clean'));
      search1.recycleOrDispose();
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));

      // default 作用域不应命中 search 池的空闲 Isolate
      final defaultRunner = HikerIsolateRunner.acquire(
        rule: rule,
        ruleFilesDirectory: sandboxDir,
      );
      await defaultRunner.initSandbox(myType: 'home', currentUrl: 'hiker://empty', page: 1);
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));
      defaultRunner.dispose();

      // search 作用域再次 acquire 应温热复用，且 __searchLeakedVar 已被重置清理
      final search2 = HikerIsolateRunner.acquire(
        rule: rule,
        ruleFilesDirectory: sandboxDir,
        poolScope: 'search',
      );
      try {
        await search2.initSandbox(myType: 'search', currentUrl: 'hiker://empty', page: 1, keyword: 'xyz');
        expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(0));
        final res2 = await search2.executeCode(rule.searchFind!);
        expect(res2.single.title, equals('clean'));
      } finally {
        search2.dispose();
      }
    });

    test('启用 Java 兼容增强且上页残留 Proxy/无原型/异常 toString 对象时，温热复用不抛 JSValue cannot convert to string', () async {
      final rule = HikerRule(
        id: 'warm_java_dirty_global_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        nativeJavaCompatibility: true,
        findRule: 'js:setResult([]);',
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      final first = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await first.initSandbox(currentUrl: 'hiker://empty', page: 1);
      final r1 = await first.executeCode(r'''js:
        globalThis.__dirtyProxy = new Proxy(function() {}, {
          get: function(_, prop) {
            if (prop === Symbol.toPrimitive) return function() { throw new Error('boom'); };
            return undefined;
          }
        });
        globalThis.__dirtyNullProto = Object.create(null);
        globalThis.__dirtyBadToString = { toString: function() { throw new Error('bad toString'); } };
        setResult([{ title: 'first-ok', url: 'hiker://empty' }]);
      ''');
      expect(r1.single.title, equals('first-ok'));
      first.recycleOrDispose();
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));

      final warm = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      try {
        await warm.initSandbox(currentUrl: 'hiker://empty', page: 1);
        expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(0));
        final r2 = await warm.executeCode(r'''js:
          var cleaned = typeof globalThis.__dirtyProxy === 'undefined' &&
              typeof globalThis.__dirtyNullProto === 'undefined' &&
              typeof globalThis.__dirtyBadToString === 'undefined';
          var hasJavaBridge = typeof findJavaClass === 'function' && typeof hasJavaClass === 'function';
          setResult([{ title: (cleaned && hasJavaBridge) ? 'warm-ok' : 'broken', url: 'hiker://empty' }]);
        ''');
        expect(r2.single.title, equals('warm-ok'));
      } finally {
        warm.dispose();
      }
    });

    test('非 Rhino 温热 Worker 复用后必须重新注册 syncRpc 会话，sync fetch 不得报 session cancelled', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        req.response.statusCode = 200;
        req.response.write('warm-fetch-ok');
        req.response.close();
      });
      final url = 'http://127.0.0.1:${server.port}/ping';
      final rule = HikerRule(
        id: 'warm_sync_rpc_reregister_rule',
        title: 'MultiSourceApp',
        url: 'hiker://empty',
        findRule: "js:setResult([{ title: String(fetch('$url') || ''), url: 'hiker://empty' }]);",
      );
      final sandboxDir = EngineFileSystemBridge.persistentRootDirectory!;

      final first = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      await first.initSandbox(currentUrl: 'hiker://empty', page: 1);
      final r1 = await first.executeHome();
      expect(r1.single.title, equals('warm-fetch-ok'));
      first.recycleOrDispose();
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));

      final warm = HikerIsolateRunner.acquire(rule: rule, ruleFilesDirectory: sandboxDir);
      try {
        await warm.initSandbox(currentUrl: 'hiker://empty', page: 1);
        expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(0));
        final r2 = await warm.executeHome();
        expect(r2.single.title, equals('warm-fetch-ok'));
      } finally {
        warm.dispose();
      }
    });
  });
}
