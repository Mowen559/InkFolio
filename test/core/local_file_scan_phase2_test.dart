import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Phase 2 存储作用域隔离、writeFile 去镜像与 Isolate 热池复用', () {
    late Directory tempRoot;
    String? prevPersistentRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dc_phase2_');
      prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
      EngineFileSystemBridge.setPersistentRootDirectory(
        '${tempRoot.path}${Platform.pathSeparator}sandbox',
      );
      HikerStorageBridge.clearMemoryCache();
      HikerIsolateWarmPool.instance.clear();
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

    test('2.1 writeFile 仅写磁盘不污染 hk_storage，getMyVar 对缺失文件键自动回读磁盘', () async {
      final persistedWrites = <String, String?>{};
      final rule = HikerRule(
        id: 'phase2_writefile_rule',
        title: 'WriteFileRule',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      final engine = HikerJsEngine(
        rule: rule,
        persistVariable: (k, v) async => persistedWrites[k] = v,
      );
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final res = await engine.executeCode('''
        js:
        writeFile('hiker://files/rules/p2/big.txt', 'DISK_ONLY_PAYLOAD');
        var viaReadFile = readFile('hiker://files/rules/p2/big.txt');
        var viaGetMyVar = getMyVar('hiker://files/rules/p2/big.txt', '');
        setResult([{ title: viaReadFile + '|' + viaGetMyVar, url: 'hiker://empty' }]);
      ''');

      expect(res.single.title, equals('DISK_ONLY_PAYLOAD|DISK_ONLY_PAYLOAD'));
      expect(persistedWrites.containsKey('hiker://files/rules/p2/big.txt'), isFalse);
      expect(persistedWrites.containsKey('WriteFileRule@hiker://files/rules/p2/big.txt'), isFalse);
      expect(
        HikerStorageBridge.snapshot.containsKey('WriteFileRule@hiker://files/rules/p2/big.txt'),
        isFalse,
      );
      engine.dispose();
    });

    test('2.2 VariableDao.getScopedVars 隔离无关规则与巨型块，并支持存量镜像清理', () async {
      final huge = 'X' * 120000;
      await AppDatabase.instance.putVar('OtherRule@blob_cache', huge);
      await AppDatabase.instance.putVar('OtherRule_Sibling@flag', 'other');
      await AppDatabase.instance.putVar('MyRule_%1@scandir', '/tmp/py_scripts');
      await AppDatabase.instance.putVar('__public__@shared_token', 'pub_ok');
      await AppDatabase.instance.putVar('lightweight_shared', 'lw_ok');
      await AppDatabase.instance.putVar('giant_unscoped_blob', huge);
      await AppDatabase.instance.putVar('hiker://files/legacy_mirror.txt', 'old_mirror');
      await AppDatabase.instance.putVar('MyRule_%1@file:///tmp/legacy.txt', 'old_mirror_2');

      final scoped = await AppDatabase.instance.getScopedVars('MyRule_%1');
      expect(scoped['MyRule_%1@scandir'], equals('/tmp/py_scripts'));
      expect(scoped['__public__@shared_token'], equals('pub_ok'));
      expect(scoped['lightweight_shared'], equals('lw_ok'));
      expect(scoped.containsKey('OtherRule@blob_cache'), isFalse);
      expect(scoped.containsKey('OtherRule_Sibling@flag'), isFalse);
      expect(scoped.containsKey('giant_unscoped_blob'), isFalse);
      expect(scoped.containsKey('hiker://files/legacy_mirror.txt'), isFalse);
      expect(scoped.containsKey('MyRule_%1@file:///tmp/legacy.txt'), isFalse);

      final memScoped = HikerStorageBridge.scopedSnapshot('MyRule_%1');
      expect(memScoped['MyRule_%1@scandir'], equals('/tmp/py_scripts'));
      expect(memScoped.containsKey('OtherRule@blob_cache'), isFalse);
      expect(memScoped.containsKey('giant_unscoped_blob'), isFalse);

      final deleted = await AppDatabase.instance.purgeLegacyFileMirrorVars();
      expect(deleted, greaterThanOrEqualTo(2));
      expect(await AppDatabase.instance.getVar('hiker://files/legacy_mirror.txt'), isNull);
    });

    test('2.3 温热 Isolate 复用、模块预清洗跳过与差量变量同步', () async {
      final paddedLib = 'var _libTag = "CORE_OK"; '
          '${List.generate(400, (i) => 'function _h$i(){return $i;}').join(' ')} '
          'module.exports = { getTag: function(){ return _libTag; } };';
      final rule = HikerRule(
        id: 'phase2_warm_pool_rule',
        title: 'WarmPoolRule',
        url: 'hiker://empty',
        pages: jsonEncode([
          {'path': 'core', 'name': 'core', 'rule': 'js:$paddedLib'},
        ]),
        findRule: '''
          js:
          var c = require('core');
          setResult([{
            title: c.getTag() + '|' + getMyVar('scan_dir', 'unset') + '|' + getMyVar('temp_rm', 'gone'),
            url: 'hiker://empty'
          }]);
        ''',
      );

      await AppDatabase.instance.putVar('WarmPoolRule@scan_dir', '/dir/v1');
      await AppDatabase.instance.putVar('WarmPoolRule@temp_rm', 'present');
      HikerStorageBridge.updateVarMemoryCache('scan_dir', '/dir/v1', 'WarmPoolRule');
      HikerStorageBridge.updateVarMemoryCache('temp_rm', 'present', 'WarmPoolRule');

      final sw1 = Stopwatch()..start();
      final r1 = await HikerIsolateRunner.execute(rule: rule, currentUrl: 'hiker://empty');
      sw1.stop();
      expect(r1.single.title, equals('CORE_OK|/dir/v1|present'));
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));

      await AppDatabase.instance.putVar('WarmPoolRule@scan_dir', '/dir/v2');
      await AppDatabase.instance.clearVar('WarmPoolRule@temp_rm');
      await AppDatabase.instance.clearVar('temp_rm');
      HikerStorageBridge.updateVarMemoryCache('scan_dir', '/dir/v2', 'WarmPoolRule');
      HikerStorageBridge.removeMemoryKeys(['WarmPoolRule@temp_rm', 'temp_rm']);

      final sw2 = Stopwatch()..start();
      final r2 = await HikerIsolateRunner.execute(rule: rule, currentUrl: 'hiker://empty');
      sw2.stop();
      expect(r2.single.title, equals('CORE_OK|/dir/v2|gone'));
      expect(HikerIsolateWarmPool.instance.debugIdleCount, equals(1));
    });
  });
}
