import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/bridge/filesystem_dir_scanner.dart';
import 'package:deepcloud_mobile/core/engine/bridge/local_script_discovery_helper.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/router/action/action_page_nav_executor.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Phase 5 E2E: nested scan + Junction + %/quotes + Files.copy + warm sub-second rescan + back(true)', () {
    late Directory tempRoot;
    String? prevPersistentRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dc_phase5_e2e_');
      prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
      EngineFileSystemBridge.setPersistentRootDirectory(
        '${tempRoot.path}${Platform.pathSeparator}sandbox',
      );
      FilesystemDirScanner.invalidateCache();
      HikerStorageBridge.clearMemoryCache();
      HikerIsolateWarmPool.instance.clear();
    });

    tearDown(() {
      HikerIsolateWarmPool.instance.clear();
      HikerStorageBridge.clearMemoryCache();
      FilesystemDirScanner.invalidateCache();
      EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('5.1 end-to-end nested folder scan, copy import, warm rescan <1000ms, zero bundled rules', () async {
      // 1. 构建真实嵌套目录（100% 字面 % 目录 + 多层子目录 + Junction/符号链接 + 120 个 .py 文件）
      final scanRoot = Directory('${tempRoot.path}${Platform.pathSeparator}100%py_vault')
        ..createSync(recursive: true);
      final subA = Directory('${scanRoot.path}${Platform.pathSeparator}sub_a')..createSync();
      final extDir = Directory('${tempRoot.path}${Platform.pathSeparator}external_linked')..createSync();

      for (int i = 0; i < 100; i++) {
        File('${scanRoot.path}${Platform.pathSeparator}mod_$i.py').writeAsStringSync('# mod $i');
      }
      for (int i = 0; i < 20; i++) {
        File('${subA.path}${Platform.pathSeparator}sub_$i.py').writeAsStringSync('# sub $i');
      }
      File('${extDir.path}${Platform.pathSeparator}linked_entry.py').writeAsStringSync('# linked');
      final linkPath = '${scanRoot.path}${Platform.pathSeparator}linked_dir';
      bool linkCreated = false;
      try {
        Link(linkPath).createSync(extDir.path);
        linkCreated = Link(linkPath).existsSync();
      } catch (_) {}

      // 写入干扰规则大变量，验证隔离
      await AppDatabase.instance.putVar('OtherNoiseRule@big_payload', 'Z' * 100000);
      final quotedDir = '"${scanRoot.path.replaceAll('\\', '/')}"';

      final rule = HikerRule(
        id: 'phase5_e2e_scan_rule',
        title: 'Phase5E2EScan',
        url: 'hiker://empty',
        findRule: '''
          js:
          var targetDir = getMyVar('scan_target', '');
          var fDir = new java.io.File(targetDir);
          var entries = fDir.listFiles() || [];
          var pyHits = 0;
          var hasLinkedDir = false;
          var firstPy = null;
          for (var i = 0; i < entries.length; i++) {
            var e = entries[i];
            if (e.isFile() && /\\.py\$/.test(e.getName())) {
              pyHits++;
              if (!firstPy) firstPy = e;
            }
            if (e.isDirectory() && e.getName() === 'linked_dir') {
              hasLinkedDir = true;
            }
          }
          var dstDir = new java.io.File('hiker://files/rules/e2e_imported');
          dstDir.mkdirs();
          var dstFile = new java.io.File('hiker://files/rules/e2e_imported', firstPy.getName());
          var copyOk = java.nio.file.Files.copy(
            firstPy.toPath(),
            dstFile.toPath(),
            java.nio.file.StandardCopyOption.REPLACE_EXISTING
          );
          var noise = getMyVar('OtherNoiseRule@big_payload', '');
          setResult([{
            title: [pyHits, hasLinkedDir, copyOk, dstFile.exists(), noise.length].join('|'),
            url: 'hiker://empty'
          }]);
        ''',
      );

      await AppDatabase.instance.putVar('Phase5E2EScan@scan_target', quotedDir);
      HikerStorageBridge.updateVarMemoryCache('scan_target', quotedDir, 'Phase5E2EScan');

      // 冷启动执行
      final swCold = Stopwatch()..start();
      final rCold = await HikerIsolateRunner.execute(rule: rule, currentUrl: 'hiker://empty');
      swCold.stop();
      expect(rCold.single.title, equals('100|$linkCreated|true|true|0'));

      // 温热复用二次扫描：断言亚秒级完成 (<1000ms)
      final swWarm = Stopwatch()..start();
      final rWarm = await HikerIsolateRunner.execute(rule: rule, currentUrl: 'hiker://empty');
      swWarm.stop();
      expect(rWarm.single.title, equals('100|$linkCreated|true|true|0'));
      expect(swWarm.elapsedMilliseconds, lessThan(1000));
      // ignore: avoid_print
      print('[Phase5 E2E] cold=${swCold.elapsedMilliseconds}ms warm=${swWarm.elapsedMilliseconds}ms');

      // 递归白盒发现校验（不污染数据库）
      final beforeRules = await AppDatabase.instance.getAllRules();
      final discovery = LocalScriptDiscoveryHelper.discover(scanRoot.path, maxDepth: 4);
      expect(discovery.items.length, equals(120 + (linkCreated ? 1 : 0)));
      final afterRules = await AppDatabase.instance.getAllRules();
      expect(afterRules.length, equals(beforeRules.length));
    });

    testWidgets('5.2 back(true) 导航返回触发刷新回调', (tester) async {
      final rule = HikerRule(
        id: 'phase5_e2e_back_rule',
        title: 'Phase5E2EBack',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      bool? refreshed;
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await ActionPageNavExecutor.execute(
        context: ctx,
        nav: HikerNavigation(kind: HikerNavKind.back, url: 'back://true'),
        item: RuleItem(title: '确认返回', url: 'back://true'),
        rule: rule,
        onVarChanged: (_, __) {},
        onRefresh: () {},
        onBack: (r) => refreshed = r,
        onPlayVideo: (_, __) {},
      );
      expect(refreshed, isTrue);
    });
  });
}
