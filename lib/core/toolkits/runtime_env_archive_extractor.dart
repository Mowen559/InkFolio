import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'runtime_env_python_helper.dart';

/// 跨平台运行时压缩包解压器（支持 .zip 与 .tar.gz / .tgz / .tar，含 Android 多 ABI 过滤与 macOS Quarantine 清理）
class RuntimeEnvArchiveExtractor {
  RuntimeEnvArchiveExtractor._();

  static const List<String> androidAbis = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];

  static String? resolveTargetAbi({String? targetAbiOverride, bool isAndroid = false, bool isMacos = false}) {
    if (targetAbiOverride != null && targetAbiOverride.trim().isNotEmpty) {
      return targetAbiOverride.trim().toLowerCase();
    }
    if (isAndroid || Platform.isAndroid) {
      return switch (Abi.current()) {
        Abi.androidArm64 => 'arm64-v8a',
        Abi.androidArm => 'armeabi-v7a',
        Abi.androidX64 => 'x86_64',
        Abi.androidIA32 => 'x86',
        _ => null,
      };
    }
    if (isMacos || Platform.isMacOS) {
      return Abi.current() == Abi.macosArm64 ? 'darwin-arm64' : 'darwin-x64';
    }
    return null;
  }

  static Future<String> extractAndPick({
    required String runtimeId,
    required List<int> bytes,
    required String fileName,
    required Directory targetDir,
    String? targetAbiOverride,
  }) async {
    final lower = fileName.toLowerCase();
    final isZip = lower.endsWith('.zip') || (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B);
    final isGzipTar = lower.endsWith('.tar.gz') ||
        lower.endsWith('.tgz') ||
        (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B);
    final isTar = lower.endsWith('.tar');

    if (!isZip && !isGzipTar && !isTar) {
      final outFile = File(p.join(targetDir.path, fileName.isEmpty ? 'runtime.bin' : fileName));
      await outFile.writeAsBytes(bytes, flush: true);
      await _markExecutableAndUnquarantine(outFile.path);
      return outFile.path;
    }

    final Archive archive;
    if (isZip) {
      archive = ZipDecoder().decodeBytes(bytes);
    } else if (isGzipTar) {
      final tarBytes = GZipDecoder().decodeBytes(bytes);
      archive = TarDecoder().decodeBytes(tarBytes);
    } else {
      archive = TarDecoder().decodeBytes(bytes);
    }

    final targetAbi = resolveTargetAbi(targetAbiOverride: targetAbiOverride);
    final isAndroidTarget = targetAbi != null && androidAbis.contains(targetAbi);
    final filterAndroidNodeAbi = runtimeId == 'node' &&
        isAndroidTarget &&
        archive.files.any((f) {
          if (!f.isFile) return false;
          final segs = f.name.replaceAll('\\', '/').toLowerCase().split('/');
          return segs.contains(targetAbi);
        });

    final extractedPaths = <String>[];
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final norm = f.name.replaceAll('\\', '/');
      if (norm.contains('..')) continue;
      if (filterAndroidNodeAbi) {
        final segs = norm.toLowerCase().split('/');
        final hasOtherAbi = androidAbis.any((abi) => abi != targetAbi && segs.contains(abi));
        if (hasOtherAbi || segs.contains('include')) continue;
      }
      final outFile = File(p.join(targetDir.path, norm.replaceAll('/', Platform.pathSeparator)));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(f.content as List<int>, flush: true);
      if (!norm.endsWith('.txt') && !norm.endsWith('.md') && !norm.endsWith('.json')) {
        await _markExecutableAndUnquarantine(outFile.path);
      }
      extractedPaths.add(outFile.path);
    }
    if (runtimeId == 'python') {
      await RuntimeEnvPythonHelper.enableEmbeddableSitePackages(targetDir);
    }
    return pickPrimaryBinary(runtimeId, extractedPaths, targetDir.path, targetAbi: targetAbi);
  }

  static String pickPrimaryBinary(String runtimeId, List<String> files, String fallbackDir, {String? targetAbi}) {
    final priorities = switch (runtimeId) {
      'node' => ['node.exe', 'libnode.so', 'node'],
      'python' => ['python.exe', 'python3', 'python', 'libpython3.so'],
      'java' => ['java.exe', 'java'],
      'thunder' => ['libxl_thunder_sdk.so', 'libthunder.so'],
      'magnet' => ['torrest.exe', 'torrest', 'rqbit.exe', 'librqbit.exe', 'librqbit', 'bt-daemon.exe'],
      _ => const <String>[],
    };
    if (targetAbi != null && targetAbi.isNotEmpty) {
      for (final candidate in priorities) {
        for (final f in files) {
          final segs = f.replaceAll('\\', '/').toLowerCase().split('/');
          if (p.basename(f).toLowerCase() == candidate && segs.contains(targetAbi)) return f;
        }
      }
    }
    for (final candidate in priorities) {
      for (final f in files) {
        if (p.basename(f).toLowerCase() == candidate) return f;
      }
    }
    if (files.isNotEmpty) {
      final exec = files.where((f) => f.endsWith('.exe') || f.endsWith('.so') || f.endsWith('.dylib')).toList();
      if (exec.isNotEmpty) return exec.first;
      return files.first;
    }
    return fallbackDir;
  }

  static Future<void> _markExecutableAndUnquarantine(String path) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['+x', path]);
    } catch (_) {}
    if (Platform.isMacOS) {
      try {
        await Process.run('xattr', ['-d', 'com.apple.quarantine', path]);
      } catch (_) {}
    }
  }
}
