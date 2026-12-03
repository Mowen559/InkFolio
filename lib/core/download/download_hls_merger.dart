import 'dart:io';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// HLS 切片合并与下载输出模式配置（合并原视频 vs 保留 M3U8 切片）
class DownloadHlsMerger {
  DownloadHlsMerger._();

  @visibleForTesting
  static String? debugConfigDirOverride;

  static Future<File> _configFile() async {
    final dirPath = debugConfigDirOverride ?? (await getApplicationSupportDirectory()).path;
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

    // 2. 纯 Dart 合并（支持 AES-128-CBC 解密 + init.mp4 头拼接）
    Uint8List? keyBytes;
    if (encKeyPath != null && encKeyPath.isNotEmpty) {
      final kf = File(encKeyPath);
      if (await kf.exists()) {
        final rawKey = await kf.readAsBytes();
        if (rawKey.length == 16) keyBytes = rawKey;
      }
    }

    final hasInitMap = initMapPath != null && initMapPath.isNotEmpty && await File(initMapPath).exists();
    final outFile = File(p.join(taskDir.path, hasInitMap ? 'media.mp4' : 'media.ts'));
    final sink = outFile.openWrite(mode: FileMode.write);
    try {
      if (hasInitMap) {
        sink.add(await File(initMapPath).readAsBytes());
      }
      for (int i = 0; i < segmentFiles.length; i++) {
        final f = segmentFiles[i];
        if (!await f.exists()) continue;
        var bytes = await f.readAsBytes();
        if (bytes.isEmpty) continue;
        if (keyBytes != null) {
          bytes = _decryptAes128Cbc(bytes, keyBytes, keyIv ?? _seqIv(i));
        }
        sink.add(bytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (!await outFile.exists() || await outFile.length() == 0) return null;
    await _cleanupHlsArtifacts(segmentFiles, localM3u8Path, encKeyPath, initMapPath);
    return (path: outFile.path, bytes: await outFile.length());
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

  static Uint8List _decryptAes128Cbc(Uint8List cipherBytes, Uint8List key, Uint8List iv) {
    try {
      final decrypter = enc.Encrypter(enc.AES(enc.Key(key), mode: enc.AESMode.cbc));
      return Uint8List.fromList(decrypter.decryptBytes(enc.Encrypted(cipherBytes), iv: enc.IV(iv)));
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
    for (final f in segmentFiles) {
      try { if (await f.exists()) await f.delete(); } catch (_) {}
    }
    for (final pth in [localM3u8Path, encKeyPath, initMapPath]) {
      if (pth != null && pth.isNotEmpty) {
        try {
          final f = File(pth);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }
}
