import 'dart:io';
import 'dart:isolate';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';

/// HLS 切片合并与下载输出模式配置（合并原视频 vs 保留 M3U8 切片）
class DownloadHlsMerger {
  DownloadHlsMerger._();

  @visibleForTesting
  static String? debugConfigDirOverride;

  static Future<File> _configFile() async {
    final dirPath = debugConfigDirOverride ?? (await AppDirectoryResolver.resolveSupportDirectory()).path;
    return File(p.join(dirPath, 'download_hls_mode.txt'));
  }

  static Future<bool> isMergeEnabled() async {
    try {
      final f = await _configFile();
      if (!await f.exists()) return true;
      return (await f.readAsString()).trim() != 'm3u8';
    } catch (_) {
      return true;
    }
  }

  static Future<void> setMergeEnabled(bool enabled) async {
    try {
      final f = await _configFile();
      await f.parent.create(recursive: true);
      await f.writeAsString(enabled ? 'merge' : 'm3u8', flush: true);
    } catch (_) {}
  }

  static Future<bool> _hasFfmpeg() async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return false;
    try {
      final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
      final res = await Process.run(exe, ['-version']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// 将已落盘的 HLS 分片合并为单个可直接播放的视频文件（优先 `ffmpeg` 封装 `.mp4`，否则纯 Dart AES 解密拼接 `.ts`/`.mp4`）
  static Future<({String path, int bytes})?> mergeToSingleVideo({
    required Directory taskDir,
    required List<File> segmentFiles,
    required String localM3u8Path,
    String? encKeyPath,
    Uint8List? keyIv,
    String? initMapPath,
  }) async {
    if (segmentFiles.isEmpty) return null;

    // 1. 桌面端优先尝试 ffmpeg 无损封装为标准 MP4（保留完整时间轴与 Seek 索引）
    if (await _hasFfmpeg()) {
      final outMp4 = File(p.join(taskDir.path, 'media.mp4'));
      try {
        final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
        final res = await Process.run(exe, [
          '-y',
          '-allowed_extensions',
          'ALL',
          '-protocol_whitelist',
          'file,http,https,tcp,tls,crypto',
          '-i',
          localM3u8Path,
          '-c',
          'copy',
          '-movflags',
          '+faststart',
          outMp4.path,
        ]);
        if (res.exitCode == 0 && await outMp4.exists() && await outMp4.length() > 0) {
          await _cleanupHlsArtifacts(segmentFiles, localM3u8Path, encKeyPath, initMapPath);
          return (path: outMp4.path, bytes: await outMp4.length());
        }
      } catch (e) {
        debugPrint('[DownloadHlsMerger] ffmpeg 封装失败，回退纯 Dart 拼接: $e');
      }
    }

    // 2. 后台 Isolate 纯 Dart 合并（支持 AES-128-CBC 解密 + init.mp4 头拼接，彻底不阻塞 UI 主线程）
    final segmentPaths = segmentFiles.map((f) => f.path).toList(growable: false);
    return Isolate.run(
      () => _mergePureDartInBackground(
        taskDirPath: taskDir.path,
        segmentPaths: segmentPaths,
        localM3u8Path: localM3u8Path,
        encKeyPath: encKeyPath,
        keyIv: keyIv,
        initMapPath: initMapPath,
      ),
    );
  }

  static ({String path, int bytes})? _mergePureDartInBackground({
    required String taskDirPath,
    required List<String> segmentPaths,
    required String localM3u8Path,
    String? encKeyPath,
    Uint8List? keyIv,
    String? initMapPath,
  }) {
    Uint8List? keyBytes;
    if (encKeyPath != null && encKeyPath.isNotEmpty) {
      final kf = File(encKeyPath);
      if (kf.existsSync()) {
        final rawKey = kf.readAsBytesSync();
        if (rawKey.length == 16) keyBytes = rawKey;
      }
    }
    final encrypter = keyBytes != null
        ? enc.Encrypter(enc.AES(enc.Key(keyBytes), mode: enc.AESMode.cbc))
        : null;

    final hasInitMap =
        initMapPath != null && initMapPath.isNotEmpty && File(initMapPath).existsSync();
    final outFile = File(p.join(taskDirPath, hasInitMap ? 'media.mp4' : 'media.ts'));
    final raf = outFile.openSync(mode: FileMode.write);
    try {
      if (hasInitMap) {
        raf.writeFromSync(File(initMapPath).readAsBytesSync());
      }
      for (int i = 0; i < segmentPaths.length; i++) {
        final f = File(segmentPaths[i]);
        if (!f.existsSync()) continue;
        var bytes = f.readAsBytesSync();
        if (bytes.isEmpty) continue;
        if (encrypter != null) {
          bytes = _decryptAes128Cbc(bytes, encrypter, keyIv ?? _seqIv(i));
        }
        raf.writeFromSync(bytes);
      }
      raf.flushSync();
    } finally {
      raf.closeSync();
    }

    if (!outFile.existsSync()) return null;
    final outLen = outFile.lengthSync();
    if (outLen <= 0) return null;
    _cleanupHlsArtifactsSync(segmentPaths, localM3u8Path, encKeyPath, initMapPath);
    return (path: outFile.path, bytes: outLen);
  }

  static Uint8List _seqIv(int seq) {
    final iv = Uint8List(16);
    var v = seq;
    for (int i = 15; i >= 0 && v > 0; i--) {
      iv[i] = v & 0xff;
      v >>= 8;
    }
    return iv;
  }

  static Uint8List _decryptAes128Cbc(
    Uint8List cipherBytes,
    enc.Encrypter decrypter,
    Uint8List iv,
  ) {
    try {
      return Uint8List.fromList(
        decrypter.decryptBytes(enc.Encrypted(cipherBytes), iv: enc.IV(iv)),
      );
    } catch (_) {
      return cipherBytes;
    }
  }

  static Future<void> _cleanupHlsArtifacts(
    List<File> segmentFiles,
    String localM3u8Path,
    String? encKeyPath,
    String? initMapPath,
  ) async {
    _cleanupHlsArtifactsSync(
      segmentFiles.map((f) => f.path).toList(growable: false),
      localM3u8Path,
      encKeyPath,
      initMapPath,
    );
  }

  static void _cleanupHlsArtifactsSync(
    List<String> segmentPaths,
    String localM3u8Path,
    String? encKeyPath,
    String? initMapPath,
  ) {
    for (final path in segmentPaths) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    for (final pth in [localM3u8Path, encKeyPath, initMapPath]) {
      if (pth != null && pth.isNotEmpty) {
        try {
          final f = File(pth);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    }
  }
}
