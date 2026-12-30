import 'dart:io';
import 'package:deepcloud_mobile/core/engine/bridge/local_script_discovery_helper.dart';
import 'package:deepcloud_mobile/core/engine/bridge/native_directory_picker.dart';
import 'package:deepcloud_mobile/core/engine/bridge/storage_permission_helper.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_models.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/local_script_discovery_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const iosChannel = MethodChannel('deepcloud/ios_directory_picker');

  tearDown(() {
    NativeDirectoryPicker.debugPickerOverride = null;
    NativeDirectoryPicker.debugIsIosOverride = null;
    NativeDirectoryPicker.debugFallbackPickerOverride = null;
    StoragePermissionHelper.debugAccessCheckerOverride = null;
    StoragePermissionHelper.debugAccessRequesterOverride = null;
    LocalScriptDiscoverySheet.debugDiscoverOverride = null;
    LocalScriptDiscoverySheet.debugImportFileOverride = null;
    LocalScriptDiscoverySheet.debugPickFallbackFilesOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(iosChannel, null);
  });

  group('NativeDirectoryPicker iOS bridge', () {
    test('acquires security-scoped handle and releases token idempotently',
        () async {
      NativeDirectoryPicker.debugIsIosOverride = true;
      final releasedTokens = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(iosChannel, (call) async {
        if (call.method == 'pickDirectory') {
          return <String, dynamic>{
            'path': '/var/mobile/Containers/Shared/AppGroup/scripts',
            'token': 'scope-token-42',
            'scoped': true,
          };
        }
        if (call.method == 'releaseScope') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          releasedTokens.add('${args['token']}');
          return true;
        }
        return null;
      });

      final handle =
          await NativeDirectoryPicker.pickDirectory(dialogTitle: '扫描目录');
      expect(handle, isNotNull);
      expect(handle!.path, '/var/mobile/Containers/Shared/AppGroup/scripts');
      expect(handle.securityScoped, isTrue);
      expect(handle.isReleased, isFalse);

      await handle.release();
      await handle.release();
      expect(handle.isReleased, isTrue);
      expect(releasedTokens, ['scope-token-42']);
    });

    test('returns null on iOS user cancel and falls back when plugin missing',
        () async {
      NativeDirectoryPicker.debugIsIosOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(iosChannel, (call) async => null);

      final cancelled = await NativeDirectoryPicker.pickDirectory();
      expect(cancelled, isNull);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(iosChannel, null);
      NativeDirectoryPicker.debugFallbackPickerOverride =
          (_) async => '/tmp/fallback_scripts';

      final fallback = await NativeDirectoryPicker.pickDirectory();
      expect(fallback, isNotNull);
      expect(fallback!.path, '/tmp/fallback_scripts');
      expect(fallback.securityScoped, isFalse);
    });
  });

  group('LocalScriptDiscoveryHelper', () {
    test('discovers py/js/json/hiker/hkzip/hkpkg and skips ignored dirs',
        () async {
      final tmp = await Directory.systemTemp.createTemp('dc_scan_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      await File(p.join(tmp.path, 'spider.py')).writeAsString('print(1)');
      await File(p.join(tmp.path, 'pkg.hkzip')).writeAsBytes([1, 2, 3]);
      await File(p.join(tmp.path, 'pack.hkpkg')).writeAsBytes([4, 5, 6]);
      await File(p.join(tmp.path, 'rule.hiker')).writeAsString('{}');
      await File(p.join(tmp.path, 'readme.md')).writeAsString('ignore');
      final gitDir = Directory(p.join(tmp.path, '.git'));
      await gitDir.create();
      await File(p.join(gitDir.path, 'ignored.py')).writeAsString('x');

      final res = LocalScriptDiscoveryHelper.discover(tmp.path);
      expect(res.accessError, isNull);
      final names = res.items.map((e) => e.name).toSet();
      expect(names, {'spider.py', 'pkg.hkzip', 'pack.hkpkg', 'rule.hiker'});
    });

    test('reports explicit accessError when directory does not exist', () {
      final missing = p.join(
        Directory.systemTemp.path,
        'non_existent_dc_dir_${DateTime.now().microsecondsSinceEpoch}',
      );
      final res = LocalScriptDiscoveryHelper.discover(missing);
      expect(res.items, isEmpty);
      expect(res.accessError, isNotNull);
      expect(res.accessError, contains('无访问权限'));
    });
  });

  group('LocalScriptDiscoverySheet UI & scope lifecycle', () {
    testWidgets(
        'keeps security scope active during import and releases after dialog closes',
        (tester) async {
      StoragePermissionHelper.debugAccessCheckerOverride = () async => true;
      var releaseCount = 0;
      var releasedDuringImport = false;
      final handle = PickedDirectoryHandle(
        path: '/mock/ios/scripts',
        securityScoped: true,
        onRelease: () async => releaseCount++,
      );
      NativeDirectoryPicker.debugPickerOverride = (_) async => handle;
      LocalScriptDiscoverySheet.debugDiscoverOverride = (path) async =>
          LocalScriptDiscoveryResult(
            rootPath: path,
            items: const [
              DiscoveredLocalScript(
                name: 'demo.hkzip',
                relativePath: 'demo.hkzip',
                fullPath: '/mock/ios/scripts/demo.hkzip',
                ext: 'hkzip',
                size: 512,
                mtimeMs: 1000,
              ),
            ],
            truncated: false,
            truncatedReason: null,
            elapsedMs: 3,
          );
      LocalScriptDiscoverySheet.debugImportFileOverride = (filePath) async {
        releasedDuringImport = handle.isReleased;
        return HikerArchiveImportResult(
          success: true,
          message: 'ok',
          importedRules: [
            HikerRule(id: 'demo_rule', title: 'Demo', url: 'https://example.com'),
          ],
          kind: HikerArchiveKind.hkZipPackage,
        );
      };

      var reloaded = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => LocalScriptDiscoverySheet.pickAndDiscover(
                  context: ctx,
                  onImported: () async => reloaded = true,
                ),
                child: const Text('扫描'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('扫描'));
      await tester.pumpAndSettle();

      expect(find.text('demo.hkzip'), findsOneWidget);
      expect(handle.isReleased, isFalse);

      await tester.tap(find.text('导入选中文件 (1)'));
      await tester.pumpAndSettle();

      expect(releasedDuringImport, isFalse);
      expect(reloaded, isTrue);
      expect(handle.isReleased, isTrue);
      expect(releaseCount, 1);
      expect(find.textContaining('已导入 1 个脚本文件'), findsOneWidget);
    });

    testWidgets('shows explicit error snackbar when directory picker throws',
        (tester) async {
      StoragePermissionHelper.debugAccessCheckerOverride = () async => true;
      NativeDirectoryPicker.debugPickerOverride =
          (_) async => throw PlatformException(code: 'no_view_controller', message: 'busy');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () =>
                    LocalScriptDiscoverySheet.pickAndDiscover(context: ctx),
                child: const Text('扫描'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('扫描'));
      await tester.pumpAndSettle();

      expect(find.textContaining('无法打开本地目录选择器'), findsOneWidget);
    });

    testWidgets(
        'displays accessError and allows fallback multi-file import',
        (tester) async {
      StoragePermissionHelper.debugAccessCheckerOverride = () async => true;
      final handle = PickedDirectoryHandle(path: '/mock/restricted');
      NativeDirectoryPicker.debugPickerOverride = (_) async => handle;
      LocalScriptDiscoverySheet.debugDiscoverOverride = (path) async =>
          LocalScriptDiscoveryResult(
            rootPath: path,
            items: const [],
            truncated: false,
            truncatedReason: null,
            accessError: '无法读取所选目录（Operation not permitted）',
            elapsedMs: 1,
          );
      LocalScriptDiscoverySheet.debugPickFallbackFilesOverride =
          () async => ['/mock/tmp/fallback.py'];
      final importedPaths = <String>[];
      LocalScriptDiscoverySheet.debugImportFileOverride = (filePath) async {
        importedPaths.add(filePath);
        return const HikerArchiveImportResult(
          success: true,
          message: 'ok',
          assetFileCount: 1,
          kind: HikerArchiveKind.pythonSource,
        );
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () =>
                    LocalScriptDiscoverySheet.pickAndDiscover(context: ctx),
                child: const Text('扫描'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('扫描'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Operation not permitted'), findsOneWidget);
      await tester.tap(find.text('改选文件'));
      await tester.pumpAndSettle();

      expect(importedPaths, ['/mock/tmp/fallback.py']);
      expect(handle.isReleased, isTrue);
      expect(find.textContaining('已导入 1 个脚本文件'), findsOneWidget);
    });

    test('pickAndImportDirectory always releases security-scoped handle',
        () async {
      final tmp = await Directory.systemTemp.createTemp('dc_dir_import_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      var released = false;
      final handle = PickedDirectoryHandle(
        path: tmp.path,
        securityScoped: true,
        onRelease: () async => released = true,
      );
      NativeDirectoryPicker.debugPickerOverride = (_) async => handle;

      final summary =
          await LocalResourceImportService.pickAndImportDirectory();
      expect(summary, isNotNull);
      expect(released, isTrue);
      expect(handle.isReleased, isTrue);
    });
  });
}
