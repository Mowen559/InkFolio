import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/bridge/filesystem_dir_scanner.dart';
import 'package:deepcloud_mobile/core/engine/bridge/filesystem_path_resolver.dart';
import 'package:deepcloud_mobile/core/engine/bridge/storage_permission_helper.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/action/action_page_nav_executor.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Phase 1 本地文件扫描、路径安全与导航/权限对齐', () {
    late Directory tempRoot;
    String? prevPersistentRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dc_phase1_scan_');
      prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
      EngineFileSystemBridge.setPersistentRootDirectory('${tempRoot.path}${Platform.pathSeparator}sandbox');
      FilesystemDirScanner.invalidateCache();
    });

    tearDown(() {
      EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
      FilesystemDirScanner.invalidateCache();
      StoragePermissionHelper.debugAccessCheckerOverride = null;
      StoragePermissionHelper.debugAccessRequesterOverride = null;
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('1.1 安全路径清洗：剥离首尾引号并保留字面 % 与合法 file:// 解码', () {
      final literalDir = Directory('${tempRoot.path}${Platform.pathSeparator}100%test%20literal')
        ..createSync(recursive: true);
      final targetFile = File('${literalDir.path}${Platform.pathSeparator}demo%1.py')
        ..writeAsStringSync('print("ok")');

      final quotedPath = '"${targetFile.path}"';
      final resolvedFromQuoted = FilesystemPathResolver.resolveReadableHikerFile(quotedPath);
      expect(resolvedFromQuoted?.path, equals(targetFile.path));
      expect(EngineFileSystemBridge.inspectPathStat(quotedPath)['exists'], isTrue);

      final uriSpaceDir = Directory('${tempRoot.path}${Platform.pathSeparator}space folder')
        ..createSync(recursive: true);
      final uriTarget = File('${uriSpaceDir.path}${Platform.pathSeparator}hello world.py')
        ..writeAsStringSync('print("uri")');
      final fileUri = Uri.file(uriTarget.path).toString();
      expect(EngineFileSystemBridge.inspectPathStat(fileUri)['isFile'], isTrue);
    });

    test('1.2 目录枚举支持 Junction/符号链接、坏链容错、扩展名过滤及 Windows / 盘符', () async {
      final scanDir = Directory('${tempRoot.path}${Platform.pathSeparator}scan_root')..createSync();
      final realSub = Directory('${tempRoot.path}${Platform.pathSeparator}external_sub')..createSync();
      File('${realSub.path}${Platform.pathSeparator}sub.py').writeAsStringSync('# sub');
      File('${scanDir.path}${Platform.pathSeparator}main.py').writeAsStringSync('# main');
      File('${scanDir.path}${Platform.pathSeparator}notes.txt').writeAsStringSync('ignore');

      final linkPath = '${scanDir.path}${Platform.pathSeparator}linked_sub';
      final brokenLinkPath = '${scanDir.path}${Platform.pathSeparator}broken_link';
      try {
        Link(linkPath).createSync(realSub.path);
        Link(brokenLinkPath).createSync('${tempRoot.path}${Platform.pathSeparator}missing_target_xyz');
      } catch (_) {}

      final filtered = EngineFileSystemBridge.listDirectoryDetailed(
        scanDir.path,
        extFilter: ['py'],
        forceRefresh: true,
      );
      final names = filtered.map((e) => e['name']).toSet();
      expect(names, contains('main.py'));
      expect(names, isNot(contains('notes.txt')));
      expect(names, isNot(contains('broken_link')));
      if (Link(linkPath).existsSync()) {
        final linkEntry = filtered.firstWhere((e) => e['name'] == 'linked_sub');
        expect(linkEntry['isDirectory'], isTrue);
        expect(linkEntry['isSymlink'], isTrue);
      }

      if (Platform.isWindows) {
        final drives = EngineFileSystemBridge.listDirectoryDetailed('/', forceRefresh: true);
        expect(drives, isNotEmpty);
        expect(drives.any((d) => d['isDirectory'] == true && d['path'].toString().endsWith(':/')), isTrue);
      }
    });

    test('1.3 java.io.File 批量 listFiles()、hiker:// 拼接、mkdirs 与 Files.copy', () async {
      final batchDir = Directory('${tempRoot.path}${Platform.pathSeparator}batch_py')..createSync();
      for (int i = 0; i < 120; i++) {
        File('${batchDir.path}${Platform.pathSeparator}spider_$i.py')
            .writeAsStringSync('# spider $i');
      }

      final rule = HikerRule(
        id: 'phase1_io_shim',
        title: 'Phase1IoShimTest',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final items = await engine.executeCode('''
        js:
        var dir = new java.io.File(${'"${batchDir.path.replaceAll('\\', '/')}"'});
        var list = dir.listFiles() || [];
        var pyCount = 0;
        var lastModOk = true;
        for (var i = 0; i < list.length; i++) {
          var f = list[i];
          if (f.isFile() && /\\.py\$/.test(f.getName())) {
            pyCount++;
            if (f.length() <= 0 || f.lastModified() <= 0) lastModOk = false;
          }
        }
        var targetDir = new java.io.File("hiker://files/rules/PyHub", "nested_out");
        var mkOk = targetDir.mkdirs() && targetDir.exists() && targetDir.isDirectory();
        var src = list[0];
        var dst = new java.io.File("hiker://files/rules/PyHub/nested_out", src.getName());
        var copyOk = java.nio.file.Files.copy(
          src.toPath(),
          dst.toPath(),
          java.nio.file.StandardCopyOption.REPLACE_EXISTING
        );
        setResult([{
          title: [pyCount, lastModOk, mkOk, copyOk, dst.exists()].join('|'),
          url: 'hiker://empty'
        }]);
      ''');

      expect(items.single.title, equals('120|true|true|true|true'));
      engine.dispose();
    });

    testWidgets('1.4 HikerNavKind.back 正确透传刷新标志到 onBack 回调', (tester) async {
      bool? backRefresh;
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              capturedCtx = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await ActionPageNavExecutor.execute(
        context: capturedCtx,
        nav: HikerNavigation(kind: HikerNavKind.back, url: 'back://true'),
        item: RuleItem(title: '返回', url: 'back://true'),
        rule: HikerRule(id: 'r1', title: 'R1', url: 'hiker://empty'),
        onVarChanged: (_, __) {},
        onRefresh: () {},
        onBack: (refresh) => backRefresh = refresh,
        onPlayVideo: (_, __) {},
      );

      expect(backRefresh, isTrue);
    });

    test('1.5 StoragePermissionHelper 外置路径判定与跨平台条件保护', () async {
      expect(StoragePermissionHelper.isAndroidExternalSharedPath('/storage/emulated/0/Download'), isTrue);
      expect(StoragePermissionHelper.isAndroidExternalSharedPath(r'\sdcard\Py'), isTrue);
      expect(StoragePermissionHelper.isAndroidExternalSharedPath('D:/scripts'), isFalse);

      // 非 Android 平台默认静默放行
      if (!Platform.isAndroid) {
        expect(await StoragePermissionHelper.hasAllFilesAccess(), isTrue);
        expect(
          await StoragePermissionHelper.ensureExternalStorageAccessIfNeeded(
            null,
            targetPath: '/storage/emulated/0/Py',
          ),
          isTrue,
        );
      }
      StoragePermissionHelper.debugAccessCheckerOverride = () async => false;
      expect(await StoragePermissionHelper.hasAllFilesAccess(), isFalse);
    });
  });
}
