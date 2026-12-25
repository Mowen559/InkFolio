import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';
import '../database/app_database.dart';
import '../download/download_service.dart';
import '../engine/bridge/filesystem_path_resolver.dart';
import '../player/danmaku/danmaku_local_cache.dart';
import '../../presentation/components/hiker_image.dart';

/// 缓存与离线存储使用指标报告（包含临时缓存 + 各品类离线下载）
class CacheReport {
  final int imageCacheBytes;
  final int ruleCacheEntries;
  final int danmakuCacheBytes;
  final int danmakuCacheEntries;
  final int sandboxCacheBytes;
  final int tempFilesBytes;
  final Map<DownloadMediaType, ({int count, int bytes})> downloadsByType;

  const CacheReport({
    required this.imageCacheBytes,
    required this.ruleCacheEntries,
    this.danmakuCacheBytes = 0,
    this.danmakuCacheEntries = 0,
    this.sandboxCacheBytes = 0,
    required this.tempFilesBytes,
    this.downloadsByType = const {},
  });

  int get totalBytes =>
      imageCacheBytes + danmakuCacheBytes + sandboxCacheBytes + tempFilesBytes;

  int get downloadTotalBytes => downloadsByType.values.fold(0, (sum, e) => sum + e.bytes);
  int get downloadTotalCount => downloadsByType.values.fold(0, (sum, e) => sum + e.count);

  String get formattedTotal => CacheManagerService.formatBytes(totalBytes);
  String get formattedImageCache => CacheManagerService.formatBytes(imageCacheBytes);
  String get formattedDanmakuCache => CacheManagerService.formatBytes(danmakuCacheBytes);
  String get formattedSandboxCache => CacheManagerService.formatBytes(sandboxCacheBytes);
  String get formattedTempFiles => CacheManagerService.formatBytes(tempFilesBytes);
  String get formattedDownloadTotal => CacheManagerService.formatBytes(downloadTotalBytes);
}

/// 客户端分层缓存统计、分项安全清理与离线存储审计中枢
class CacheManagerService {
  CacheManagerService._();
  static final CacheManagerService instance = CacheManagerService._();

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// 桌面端系统 %TEMP% 为全局共享目录，仅统计与清理本应用专属前缀文件/目录，防止误算或误删其他软件临时文件
  static bool isAppOwnedTempEntry(String baseName) {
    if (!_isDesktop) return true;
    final lower = baseName.toLowerCase();
    return lower.startsWith('deepcloud_') ||
        lower.startsWith('hiker_') ||
        lower.startsWith('webdav_') ||
        lower.startsWith('dcbackup') ||
        lower.startsWith('hkzip') ||
        lower.startsWith('dclive_') ||
        lower.endsWith('.dcbackup') ||
        lower.endsWith('.hkzip');
  }

  /// 异步统计全端各类可挥发缓存及按品类划分的离线下载占用
  Future<CacheReport> getCacheReport() async {
    int imageBytes = 0;
    int tempBytes = 0;
    int ruleCount = 0;
    int dmBytes = 0;
    int dmCount = 0;
    int sandboxBytes = 0;
    Map<DownloadMediaType, ({int count, int bytes})> dlStats = const {};

    try {
      final tempDir = await AppDirectoryResolver.resolveCacheDirectory();
      if (tempDir.existsSync()) {
        final imgCacheDir = Directory(p.join(tempDir.path, HikerImageCacheManager.key));
        if (imgCacheDir.existsSync()) {
          imageBytes = await _calculateDirectorySize(imgCacheDir);
        }

        await for (final entity in tempDir.list(followLinks: false)) {
          final base = p.basename(entity.path);
          if (entity is Directory &&
              (base == HikerImageCacheManager.key || base == DanmakuLocalCache.dirName)) {
            continue;
          }
          if (!isAppOwnedTempEntry(base)) continue;
          if (entity is File) {
            tempBytes += await entity.length().catchError((_) => 0);
          } else if (entity is Directory) {
            tempBytes += await _calculateDirectorySize(entity);
          }
        }
      }
    } catch (_) {}

    try {
      final dmStats = await DanmakuLocalCache.getStats();
      dmCount = dmStats.entryCount;
      dmBytes = dmStats.totalBytes;
    } catch (_) {}

    try {
      ruleCount = await AppDatabase.instance.getRuleCacheCount();
    } catch (_) {}

    for (final dir in _sandboxCacheDirs()) {
      if (dir.existsSync()) {
        sandboxBytes += await _calculateDirectorySize(dir);
      }
    }

    try {
      dlStats = await DownloadService.instance.getStorageStatsByType();
    } catch (_) {}

    return CacheReport(
      imageCacheBytes: imageBytes,
      ruleCacheEntries: ruleCount,
      danmakuCacheBytes: dmBytes,
      danmakuCacheEntries: dmCount,
      sandboxCacheBytes: sandboxBytes,
      tempFilesBytes: tempBytes,
      downloadsByType: dlStats,
    );
  }

  List<Directory> _sandboxCacheDirs() {
    final root = FilesystemPathResolver.persistentRootDirectory;
    if (root == null || root.isEmpty) return const [];
    return [
      Directory(p.join(root, 'cache')),
      Directory(p.join(root, '_cache')),
    ];
  }

  /// 清理图片文件与解码内存缓存
  ///
  /// 历史实现只调 `emptyCache()` + Flutter 内存缓存，实测点「图片缓存-清理」后体积不变：
  /// 图片实际落在 flutter_cache_manager 的本地目录里，那个目录不归 emptyCache 管；
  /// 这里补上磁盘目录清扫 + 双次内存清理，保证体积真的归零。
  Future<void> clearImageCache() async {
    try {
      await HikerImageCacheManager.instance.emptyCache();
    } catch (_) {}
    for (final dir in await _imageCacheDirs()) {
      if (dir.existsSync()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    PaintingBinding.instance.imageCache.clear();
    HikerImageFallbackFetcher.instance.clearCache();
    await clearHikerFilesCache();
  }

  /// 落盘缓存清理：`hiker://files/cache/`
  ///
  /// 规则侧把图片/视频等大文件落到这里（约定见 mohai-rule-authoring 技能），
  /// 清理时直接整目录删，保证「图片缓存-清理」按钮真的把落盘体积清掉。
  Future<void> clearHikerFilesCache() async {
    final root = FilesystemPathResolver.persistentRootDirectory;
    if (root == null || root.isEmpty) return;
    for (final sub in ['cache', 'image_cache', 'video_cache']) {
      final dir = Directory(p.join(root, 'deepcloud_hiker_files', sub));
      if (!dir.existsSync()) continue;
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<List<Directory>> _imageCacheDirs() async {
    final out = <Directory>[];
    try {
      final tmp = await getTemporaryDirectory();
      out.add(Directory(p.join(tmp.path, 'libCachedImageData')));
    } catch (_) {}
    try {
      final support = await getApplicationSupportDirectory();
      out.add(Directory(p.join(support.path, 'libCachedImageData')));
      out.add(Directory(p.join(support.path, 'image_cache')));
    } catch (_) {}
    for (final dir in out) {
      if (dir.existsSync()) {
        try {
          for (final f in dir.listSync(recursive: true)) {
            if (f is File) await f.delete();
          }
        } catch (_) {}
      }
    }
    return out;
  }

  /// 清理本地弹幕缓存
  Future<void> clearDanmakuCache() async {
    try {
      await DanmakuLocalCache.clearAll();
    } catch (_) {}
  }

  /// 清理规则 SWR 首页快照与沙箱规则 `_cache` / `cache` 目录
  Future<void> clearRuleAndSandboxCache() async {
    try {
      await AppDatabase.instance.clearAllRuleCaches();
    } catch (_) {}
    for (final dir in _sandboxCacheDirs()) {
      if (dir.existsSync()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 清理系统临时目录残余文件
  Future<void> clearTempFiles() async {
    try {
      final tempDir = await AppDirectoryResolver.resolveCacheDirectory();
      if (tempDir.existsSync()) {
        await for (final entity in tempDir.list(followLinks: false)) {
          final base = p.basename(entity.path);
          if (entity is Directory &&
              (base == HikerImageCacheManager.key || base == DanmakuLocalCache.dirName)) {
            continue;
          }
          if (!isAppOwnedTempEntry(base)) continue;
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 按媒体类型清理离线下载（仅在用户明确针对某品类触发删除时调用）
  Future<int> clearDownloadsByType(DownloadMediaType type) =>
      DownloadService.instance.deleteTasksByMediaType(type);

  /// 一键安全清理所有挥发性临时缓存（绝不误删用户规则、收藏、历史与主动离线下载媒体）
  Future<void> clearAllCaches() async {
    await clearImageCache();
    await clearRuleAndSandboxCache();
    await clearDanmakuCache();
    await clearTempFiles();
  }

  static Future<int> _calculateDirectorySize(Directory dir) async {
    int total = 0;
    try {
      if (!dir.existsSync()) return 0;
      await for (final file in dir.list(recursive: true, followLinks: false)) {
        if (file is File) {
          total += await file.length().catchError((_) => 0);
        }
      }
    } catch (_) {}
    return total;
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    int i = (math.log(bytes) / math.log(1024)).floor();
    if (i >= suffixes.length) i = suffixes.length - 1;
    double size = bytes / math.pow(1024, i);
    return '${size.toStringAsFixed(size >= 10 || i == 0 ? 0 : 1)} ${suffixes[i]}';
  }
}
