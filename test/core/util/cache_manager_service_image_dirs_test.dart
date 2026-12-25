import 'dart:io';

import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('imageCacheDirsFrom', () {
    test('Android: temp==cache 时含 <cache>/hiker_image_cache 且去重', () {
      const base = '/data/user/0/com.deepcloud.app.deepcloud_mobile/cache';
      final dirs = CacheManagerService.imageCacheDirsFrom(
        tempPath: base,
        cachePath: base,
        supportPath: '/data/user/0/com.deepcloud.app.deepcloud_mobile/files',
      );
      final paths = dirs.map((d) => p.normalize(d.path)).toSet();
      // 回归点：旧实现只有 libCachedImageData/image_cache，缺了真实落盘目录
      final realDir = p.normalize(p.join(base, 'hiker_image_cache'));
      expect(paths, contains(realDir));
      // temp 与 cache 同路径时不得重复列出
      expect(dirs.where((d) => p.normalize(d.path) == realDir).length, 1);
      expect(paths, contains(p.normalize(p.join(base, 'libCachedImageData'))));
      expect(
        paths,
        contains(p.normalize(
          p.join('/data/user/0/com.deepcloud.app.deepcloud_mobile/files', 'image_cache'),
        )),
      );
    });

    test('Desktop: 系统临时目录与便携 cache 目录都并入', () {
      final dirs = CacheManagerService.imageCacheDirsFrom(
        tempPath: r'C:\Users\u\AppData\Local\Temp',
        cachePath: r'C:\apps\InkFolio\data\cache',
        supportPath: r'C:\Users\u\AppData\Roaming\deepcloud',
      );
      final paths = dirs.map((d) => p.normalize(d.path)).toList();
      expect(paths, contains(p.join(r'C:\Users\u\AppData\Local\Temp', 'hiker_image_cache')));
      expect(paths, contains(p.join(r'C:\apps\InkFolio\data\cache', 'hiker_image_cache')));
      expect(paths, contains(p.join(r'C:\Users\u\AppData\Roaming\deepcloud', 'image_cache')));
      expect(paths.length, 6);
    });

    test('空路径被忽略', () {
      final dirs = CacheManagerService.imageCacheDirsFrom(tempPath: '  ', cachePath: null, supportPath: null);
      expect(dirs, isEmpty);
    });
  });

  group('purgeImageCacheDirs', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('cache_purge_test_');
    });

    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('清空目录内文件并统计文件数与字节数，保留 cache 目录本身', () async {
      final imgDir = Directory(p.join(root.path, 'hiker_image_cache'))..createSync(recursive: true);
      File(p.join(imgDir.path, 'a.jpg')).writeAsBytesSync(List<int>.filled(100, 1));
      Directory(p.join(imgDir.path, 'sub')).createSync();
      File(p.join(imgDir.path, 'sub', 'b.jpg')).writeAsBytesSync(List<int>.filled(250, 2));
      final missing = Directory(p.join(root.path, 'never_existed'));
      final legacy = Directory(p.join(root.path, 'libCachedImageData', 'inner'))..createSync(recursive: true);
      File(p.join(legacy.path, 'c.jpg')).writeAsBytesSync(List<int>.filled(50, 3));

      final r = await CacheManagerService.purgeImageCacheDirs([imgDir, missing]);
      expect(r.$1, 1);
      expect(r.$2, 2);
      expect(r.$3, 350);
      expect(r.$4, isEmpty);
      // 1.1.21：不整目录删除 cache 类目录，只清空其中的文件
      expect(imgDir.existsSync(), isTrue);
      expect(File(p.join(imgDir.path, 'a.jpg')).existsSync(), isFalse);
      expect(File(p.join(imgDir.path, 'sub', 'b.jpg')).existsSync(), isFalse);
      expect(missing.existsSync(), isFalse);
      // 未列入清单的目录不得误删
      expect(Directory(p.join(root.path, 'libCachedImageData')).existsSync(), isTrue);
      expect(File(p.join(legacy.path, 'c.jpg')).existsSync(), isTrue);
    });
  });
}
