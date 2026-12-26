import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/filesystem_path_resolver.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';

void main() {
  test('isHikerCacheName 忽略大小写匹配 cache', () {
    expect(CacheManagerService.isHikerCacheName('cache'), isTrue);
    expect(CacheManagerService.isHikerCacheName('_cache'), isTrue);
    expect(CacheManagerService.isHikerCacheName('cache_tmp'), isTrue);
    expect(CacheManagerService.isHikerCacheName('foo_cache'), isTrue);
    expect(CacheManagerService.isHikerCacheName('CaChe2'), isTrue);
    expect(CacheManagerService.isHikerCacheName('rules'), isFalse);
    expect(CacheManagerService.isHikerCacheName('rou_plain.m3u8'), isFalse);
  });

  test('isHikerCacheMediaFileName 只认图片/视频格式', () {
    for (final name in [
      'a.jpg', 'b.JPEG', 'c.png', 'd.webp', 'e.gif', 'f.bmp', 'g.avif', 'h.heic',
      'v.mp4', 'v.MKV', 'v.mov', 'v.ts', 'v.m3u8', 'v.flv', 'v.webm',
    ]) {
      expect(CacheManagerService.isHikerCacheMediaFileName(name), isTrue,
          reason: name);
    }
    for (final name in [
      'rule.json', 'note.txt', 'req.js', 'x.bin', 'data.db', 'noext',
      'trailingdot.', '.hidden',
    ]) {
      expect(CacheManagerService.isHikerCacheMediaFileName(name), isFalse,
          reason: name);
    }
  });

  test('scanHikerCacheMediaFiles 只收 cache 类文件夹内的图片视频文件', () {
    final root = Directory.systemTemp.createTempSync('hiker_cache_scan_');
    final sep = Platform.pathSeparator;
    final hiker = Directory('${root.path}${sep}deepcloud_hiker_files');
    try {
      hiker.createSync(recursive: true);
      void writeFile(String rel, int bytes) {
        final f = File('${hiker.path}${sep}${rel.replaceAll('/', sep)}');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(List<int>.filled(bytes, 7));
      }

      writeFile('cache/rou_a.m3u8', 10);
      writeFile('_cache/hongguo.mp4', 20);
      writeFile('cache_tmp/x.bin', 30);
      writeFile('image_cache/i.jpg', 40);
      writeFile('video_cache/v.ts', 50);
      writeFile('sub/nested_cache/deep.bin', 60);
      writeFile('sub/nested_cache/pic.JPG', 65);
      writeFile('CacheUpper/u.bin', 70);
      writeFile('CacheUpper/clip.MP4', 75);
      writeFile('rules/rule_ok.json', 80);
      writeFile('rou_plain.m3u8', 100);
      writeFile('loose_cache.mp4', 90);
      writeFile('loose_cache.json', 91);

      final folders = CacheManagerService.scanHikerCacheFolders(hiker);
      final folderNames = folders.map((d) => d.path.split(sep).last).toList()
        ..sort();
      expect(folderNames,
          ['CacheUpper', '_cache', 'cache', 'cache_tmp', 'image_cache', 'nested_cache', 'video_cache']);

      final media = CacheManagerService.scanHikerCacheMediaFiles(hiker);
      final names = media.map((f) => f.path.split(sep).last).toList()..sort();
      expect(names, ['clip.MP4', 'hongguo.mp4', 'i.jpg', 'loose_cache.mp4', 'pic.JPG', 'rou_a.m3u8', 'v.ts']);
    } finally {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('purgeHikerCacheMediaFiles 只删图片视频文件，保留 cache 文件夹与非媒体文件', () async {
    final root = Directory.systemTemp.createTempSync('hiker_cache_purge_');
    final sep = Platform.pathSeparator;
    final hiker = Directory('${root.path}${sep}deepcloud_hiker_files');
    try {
      hiker.createSync(recursive: true);
      void writeFile(String rel, int bytes) {
        final f = File('${hiker.path}${sep}${rel.replaceAll('/', sep)}');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(List<int>.filled(bytes, 7));
      }

      writeFile('cache/rou_a.m3u8', 10);
      writeFile('_cache/hongguo.mp4', 20);
      writeFile('cache_tmp/x.bin', 30);
      writeFile('image_cache/i.jpg', 40);
      writeFile('video_cache/v.ts', 50);
      writeFile('sub/nested_cache/deep.bin', 60);
      writeFile('sub/nested_cache/pic.JPG', 65);
      writeFile('CacheUpper/u.bin', 70);
      writeFile('CacheUpper/clip.MP4', 75);
      writeFile('rules/rule_ok.json', 80);
      writeFile('rou_plain.m3u8', 100);
      writeFile('loose_cache.mp4', 90);
      writeFile('loose_cache.json', 91);

      final media = CacheManagerService.scanHikerCacheMediaFiles(hiker);
      final stat = await CacheManagerService.purgeHikerCacheMediaFiles(media);
      expect(stat.$1, 7);
      expect(stat.$2, 10 + 20 + 40 + 50 + 65 + 75 + 90);
      expect(CacheManagerService.scanHikerCacheMediaFiles(hiker), isEmpty);

      // cache 类文件夹本身不被删除
      for (final rel in ['cache', '_cache', 'cache_tmp', 'image_cache', 'video_cache', 'sub/nested_cache', 'CacheUpper']) {
        expect(Directory('${hiker.path}${sep}${rel.replaceAll('/', sep)}').existsSync(), isTrue, reason: rel);
      }
      // 非媒体文件保留
      for (final rel in ['cache_tmp/x.bin', 'sub/nested_cache/deep.bin', 'CacheUpper/u.bin', 'loose_cache.json']) {
        expect(File('${hiker.path}${sep}${rel.replaceAll('/', sep)}').existsSync(), isTrue, reason: rel);
      }
      // 缓存文件夹外的文件一律不动
      expect(File('${hiker.path}${sep}rules${sep}rule_ok.json').existsSync(), isTrue);
      expect(File('${hiker.path}${sep}rou_plain.m3u8').existsSync(), isTrue);
    } finally {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('hikerFilesRoot 直接使用 persistentRootDirectory，不再双拼 deepcloud_hiker_files', () {
    final tmp = Directory.systemTemp.createTempSync('hiker_root_');
    final sep = Platform.pathSeparator;
    final hikerRoot = Directory('${tmp.path}${sep}deepcloud_hiker_files');
    try {
      final cacheDir = Directory('${hikerRoot.path}${sep}_cache');
      cacheDir.createSync(recursive: true);
      File('${cacheDir.path}${sep}probe.jpg').writeAsBytesSync([1, 2, 3]);
      File('${cacheDir.path}${sep}keep.json').writeAsStringSync('{}');
      FilesystemPathResolver.setPersistentRootDirectory(hikerRoot.path);
      final resolved = CacheManagerService.hikerFilesRoot();
      expect(resolved?.path, hikerRoot.path);
      final folders = CacheManagerService.scanHikerCacheFolders(resolved);
      expect(folders.map((e) => e.path.split(sep).last), ['_cache']);
      final media = CacheManagerService.scanHikerCacheMediaFiles(resolved);
      expect(media.map((e) => e.path.split(sep).last), ['probe.jpg']);
    } finally {
      FilesystemPathResolver.setPersistentRootDirectory(null);
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
