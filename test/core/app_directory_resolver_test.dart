import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/config/app_directory_resolver.dart';

void main() {
  group('AppDirectoryResolver Windows 同级便携 data 目录测试', () {
    setUp(() => AppDirectoryResolver.resetCacheForTest());
    tearDown(() => AppDirectoryResolver.resetCacheForTest());

    test('Windows 下可写程序目录优先解析到 <exeDir>/data 与 <exeDir>/data/cache', () async {
      final root = Directory.systemTemp.createTempSync('dc_portable_dir_');
      try {
        final fakeExe = p.join(root.path, 'deepcloud_mobile.exe');
        final support = await AppDirectoryResolver.resolveSupportDirectory(
          isWindowsOverride: true,
          executablePathOverride: fakeExe,
          fallbackSupportDir: () async => Directory(p.join(root.path, 'fallback_support')),
        );
        final cache = await AppDirectoryResolver.resolveCacheDirectory(
          isWindowsOverride: true,
          executablePathOverride: fakeExe,
          fallbackTempDir: () async => Directory(p.join(root.path, 'fallback_temp')),
        );

        expect(p.normalize(support.path), p.normalize(p.join(root.path, 'data')));
        expect(p.normalize(cache.path), p.normalize(p.join(root.path, 'data', 'cache')));
        expect(support.existsSync(), isTrue);
        expect(cache.existsSync(), isTrue);
        expect(
          AppDirectoryResolver.isPortableWindowsDataActive(isWindowsOverride: true, executablePathOverride: fakeExe),
          isTrue,
        );
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('非 Windows 平台或无效路径时回落系统目录而不污染 exe 同级目录', () async {
      final root = Directory.systemTemp.createTempSync('dc_non_win_dir_');
      try {
        final fakeExe = p.join(root.path, 'deepcloud_mobile');
        final fallbackSup = Directory(p.join(root.path, 'os_support'));
        final fallbackTmp = Directory(p.join(root.path, 'os_temp'));

        final support = await AppDirectoryResolver.resolveSupportDirectory(
          isWindowsOverride: false,
          executablePathOverride: fakeExe,
          fallbackSupportDir: () async => fallbackSup,
        );
        final cache = await AppDirectoryResolver.resolveCacheDirectory(
          isWindowsOverride: false,
          executablePathOverride: fakeExe,
          fallbackTempDir: () async => fallbackTmp,
        );

        expect(support.path, fallbackSup.path);
        expect(cache.path, fallbackTmp.path);
        expect(Directory(p.join(root.path, 'data')).existsSync(), isFalse);
      } finally {
        root.deleteSync(recursive: true);
      }
    });
  });
}
