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

  test('scanHikerCacheEntries 与 purgeHikerCacheEntries 清理全部含 cache 条目且保留其他文件', () async {
    final root = Directory.systemTemp.createTempSync('hiker_cache_purge_');
    final sep = Platform.pathSeparator;
    final hiker = Directory('${root.path}${sep}deepcloud_hiker_files');
    try {
      hiker.createSync(recursive: true);
      void writeFile(String rel, int bytes) {
        final f = File('${hiker.path}$sep${rel.replaceAll('/', sep)}');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(List<int>.filled(bytes, 7));
      }

      writeFile('cache/rou_a.m3u8', 10);
      writeFile('_cache/hongguo.mp4', 20);
      writeFile('cache_tmp/x.bin', 30);
      writeFile('image_cache/i.jpg', 40);
      writeFile('video_cache/v.ts', 50);
      writeFile('sub/nested_cache/deep.bin', 60);
      writeFile('CacheUpper/u.bin', 70);
      writeFile('rules/rule_ok.json', 80);
      writeFile('rou_plain.m3u8', 100);

      final entries = CacheManagerService.scanHikerCacheEntries(hiker);
      final names = entries.map((e) => e.path.split(sep).last).toList()..sort();
      expect(names, ['CacheUpper', '_cache', 'cache', 'cache_tmp', 'image_cache', 'nested_cache', 'video_cache']);

      final stat = await CacheManagerService.purgeHikerCacheEntries(entries);
      expect(stat.$1, 7);
      expect(stat.$2, 7);
      expect(stat.$3, 10 + 20 + 30 + 40 + 50 + 60 + 70);
      expect(CacheManagerService.scanHikerCacheEntries(hiker), isEmpty);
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
      File('${cacheDir.path}${sep}probe.bin').writeAsBytesSync([1, 2, 3]);
      FilesystemPathResolver.setPersistentRootDirectory(hikerRoot.path);
      final resolved = CacheManagerService.hikerFilesRoot();
      expect(resolved?.path, hikerRoot.path);
      final entries = CacheManagerService.scanHikerCacheEntries(resolved);
      expect(entries.map((e) => e.path.split(sep).last), ['_cache']);
    } finally {
      FilesystemPathResolver.setPersistentRootDirectory(null);
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}

