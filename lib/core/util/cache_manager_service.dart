import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../database/app_database.dart';
import '../../presentation/components/hiker_image.dart';

/// 缓存与存储使用指标报告
class CacheReport {
  final int imageCacheBytes;
  final int ruleCacheEntries;
  final int tempFilesBytes;

  const CacheReport({
    required this.imageCacheBytes,
    required this.ruleCacheEntries,
    required this.tempFilesBytes,
  });

  int get totalBytes => imageCacheBytes + tempFilesBytes;
  String get formattedTotal => CacheManagerService.formatBytes(totalBytes);
  String get formattedImageCache => CacheManagerService.formatBytes(imageCacheBytes);
  String get formattedTempFiles => CacheManagerService.formatBytes(tempFilesBytes);
}

/// 客户端缓存统计与安全清理中枢
class CacheManagerService {
  CacheManagerService._();
  static final CacheManagerService instance = CacheManagerService._();

  /// 异步统计全端各类可挥发缓存
  Future<CacheReport> getCacheReport() async {
    int imageBytes = 0;
    int tempBytes = 0;
    int ruleCount = 0;

    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        final imgCacheDir = Directory(p.join(tempDir.path, HikerImageCacheManager.key));
        if (imgCacheDir.existsSync()) {
          imageBytes = await _calculateDirectorySize(imgCacheDir);
        }

        // 统计其它临时测试与下载分片
        await for (final entity in tempDir.list(followLinks: false)) {
          if (entity is Directory && p.basename(entity.path) == HikerImageCacheManager.key) {
            continue;
          }
          if (entity is File) {
            tempBytes += await entity.length().catchError((_) => 0);
          } else if (entity is Directory) {
            tempBytes += await _calculateDirectorySize(entity);
          }
        }
      }
    } catch (_) {}

    try {
      ruleCount = await AppDatabase.instance.getRuleCacheCount();
    } catch (_) {}

    return CacheReport(
      imageCacheBytes: imageBytes,
      ruleCacheEntries: ruleCount,
      tempFilesBytes: tempBytes,
    );
  }

  /// 一键安全清理所有挥发性临时缓存（绝不触碰用户规则、收藏、历史与持久化变量）
  Future<void> clearAllCaches() async {
    // 1. 清理磁盘图片缓存与内存位图引用
    try {
      await HikerImageCacheManager.instance.emptyCache();
    } catch (_) {}
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    HikerImageFallbackFetcher.instance.clearMemory();

    // 2. 清理数据库离线 SWR 规则页面首帧快照
    try {
      await AppDatabase.instance.clearAllRuleCaches();
    } catch (_) {}

    // 3. 递归清理系统临时目录中的缓存残留
    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        await for (final entity in tempDir.list(followLinks: false)) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 递归计算指定目录总字节数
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

  /// 友好的字节人类可读格式化工具
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    int i = (math.log(bytes) / math.log(1024)).floor();
    if (i >= suffixes.length) i = suffixes.length - 1;
    double size = bytes / math.pow(1024, i);
    return '${size.toStringAsFixed(size >= 10 || i == 0 ? 0 : 1)} ${suffixes[i]}';
  }
}
