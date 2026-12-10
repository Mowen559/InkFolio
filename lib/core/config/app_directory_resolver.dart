import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 统一应用持久化数据与缓存目录解析器
///
/// - Windows 桌面端优先使用与可执行文件同级的 `<exeDir>/data`（缓存放在 `<exeDir>/data/cache`），实现绿色便携且数据/运行时/缓存随程序存放；
/// - 若程序安装在受系统权限保护的只读目录（如 Program Files 且无写权限），或运行于非 Windows 平台 / 测试运行器中，自动回落至系统 `ApplicationSupportDirectory` / `TemporaryDirectory`。
class AppDirectoryResolver {
  AppDirectoryResolver._();

  static String? _cachedWindowsDataDir;

  @visibleForTesting
  static void resetCacheForTest() {
    _cachedWindowsDataDir = null;
  }

  static bool _isTestRunnerExecutable(String exePath) {
    final name = p.basename(exePath).toLowerCase();
    return name.contains('flutter_tester') || name == 'dart.exe' || name == 'dart';
  }

  static Directory? _tryResolveWritablePortableDataDir({
    required bool isWindows,
    required String executablePath,
    required bool allowProbeInTest,
  }) {
    if (!isWindows || kIsWeb) return null;
    if (!allowProbeInTest && _isTestRunnerExecutable(executablePath)) return null;
    final exeDir = p.dirname(executablePath);
    if (exeDir.trim().isEmpty) return null;
    final candidate = Directory(p.join(exeDir, 'data'));
    try {
      if (!candidate.existsSync()) candidate.createSync(recursive: true);
      final probe = File(p.join(candidate.path, '.dc_write_probe'));
      probe.writeAsStringSync('ok', flush: true);
      probe.deleteSync();
      return candidate;
    } catch (_) {
      return null;
    }
  }

  /// 解析持久化应用支持目录（Windows 便携优先 `<exeDir>/data`，其余端走系统 AppSupport）
  static Future<Directory> resolveSupportDirectory({
    bool? isWindowsOverride,
    String? executablePathOverride,
    Future<Directory> Function()? fallbackSupportDir,
  }) async {
    final hasExplicitTestOverride = isWindowsOverride != null || executablePathOverride != null;
    final isWin = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    final exePath = executablePathOverride ?? (kIsWeb ? '' : Platform.resolvedExecutable);

    if (!hasExplicitTestOverride && isWin && _cachedWindowsDataDir != null) {
      final cached = Directory(_cachedWindowsDataDir!);
      if (!cached.existsSync()) cached.createSync(recursive: true);
      return cached;
    }

    final portable = _tryResolveWritablePortableDataDir(
      isWindows: isWin,
      executablePath: exePath,
      allowProbeInTest: hasExplicitTestOverride,
    );
    if (portable != null) {
      if (!hasExplicitTestOverride) _cachedWindowsDataDir = portable.path;
      return portable;
    }
    return await (fallbackSupportDir ?? getApplicationSupportDirectory)();
  }

  /// 解析临时/磁盘缓存目录（Windows 便携优先 `<exeDir>/data/cache`，其余端走系统 Temp）
  static Future<Directory> resolveCacheDirectory({
    bool? isWindowsOverride,
    String? executablePathOverride,
    Future<Directory> Function()? fallbackTempDir,
    Future<Directory> Function()? fallbackSupportDir,
  }) async {
    final hasExplicitTestOverride = isWindowsOverride != null || executablePathOverride != null;
    final isWin = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    final exePath = executablePathOverride ?? (kIsWeb ? '' : Platform.resolvedExecutable);

    final portable = (!hasExplicitTestOverride && isWin && _cachedWindowsDataDir != null)
        ? Directory(_cachedWindowsDataDir!)
        : _tryResolveWritablePortableDataDir(
            isWindows: isWin,
            executablePath: exePath,
            allowProbeInTest: hasExplicitTestOverride,
          );
    if (portable != null) {
      if (!hasExplicitTestOverride) _cachedWindowsDataDir = portable.path;
      final cacheDir = Directory(p.join(portable.path, 'cache'));
      if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
      return cacheDir;
    }
    return await (fallbackTempDir ?? getTemporaryDirectory)();
  }

  /// 判断当前是否已启用 Windows 同级便携 `data` 目录
  static bool isPortableWindowsDataActive({
    bool? isWindowsOverride,
    String? executablePathOverride,
  }) {
    final hasExplicitTestOverride = isWindowsOverride != null || executablePathOverride != null;
    final isWin = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    final exePath = executablePathOverride ?? (kIsWeb ? '' : Platform.resolvedExecutable);
    return _tryResolveWritablePortableDataDir(
          isWindows: isWin,
          executablePath: exePath,
          allowProbeInTest: hasExplicitTestOverride,
        ) !=
        null;
  }
}
