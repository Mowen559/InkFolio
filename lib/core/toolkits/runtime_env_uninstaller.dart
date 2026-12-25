import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../engine/python/python_executable_resolver.dart';
import '../player/magnet/magnet_local_daemon_launcher.dart';
import '../workbench/code_environment_config.dart';
import 'runtime_env_detector_service.dart';

/// 沙箱运行时存在性判定与卸载清理助手（仅清理应用沙箱目录，绝不误删系统全局工具）
class RuntimeEnvUninstaller {
  RuntimeEnvUninstaller._();

  static const Set<String> uninstallableIds = {
    'python',
    'node',
    'java',
    'magnet',
    'thunder'
  };

  /// 磁力运行目录下由 Tracker 订阅与守护配置产生的元数据文件（不代表已安装 BT 引擎）
  static const Set<String> _magnetMetaFiles = {
    'trackers.txt',
    'settings.json',
  };

  static bool _isMagnetMetaFile(String filePath) =>
      _magnetMetaFiles.contains(p.basename(filePath).toLowerCase());

  static String resolveSandboxRoot([Directory? overrideRoot]) =>
      overrideRoot?.path ??
      EngineFileSystemBridge.persistentRootDirectory ??
      Directory.systemTemp.path;

  static Directory resolveRuntimeDir(String runtimeId,
      [Directory? overrideRoot]) {
    final safeId = uninstallableIds.contains(runtimeId) ? runtimeId : 'custom';
    return Directory(
        p.join(resolveSandboxRoot(overrideRoot), 'runtimes', safeId));
  }

  static bool isPathInsideDir(String candidatePath, String parentDir) {
    final cleanCandidate = candidatePath.trim();
    final cleanParent = parentDir.trim();
    if (cleanCandidate.isEmpty || cleanParent.isEmpty) return false;
    final normC = p.normalize(cleanCandidate);
    final normP = p.normalize(cleanParent);
    if (Platform.isWindows) {
      final lc = normC.toLowerCase();
      final lp = normP.toLowerCase();
      return lc == lp ||
          lc.startsWith('$lp${Platform.pathSeparator}') ||
          lc.startsWith('$lp/');
    }
    return normC == normP ||
        normC.startsWith('$normP${Platform.pathSeparator}') ||
        normC.startsWith('$normP/');
  }

  static bool _dirHasEntries(Directory dir, {bool ignoreMagnetMeta = false}) {
    if (!dir.existsSync()) return false;
    try {
      for (final entry in dir.listSync(followLinks: false)) {
        if (ignoreMagnetMeta && entry is File && _isMagnetMetaFile(entry.path)) {
          continue;
        }
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 判断某运行时是否在应用沙箱内存在可卸载安装产物
  static bool hasSandboxArtifact(
    String runtimeId, {
    String? binaryPath,
    Directory? sandboxRootOverride,
  }) {
    final root = resolveSandboxRoot(sandboxRootOverride);
    final runtimeDir = resolveRuntimeDir(runtimeId, sandboxRootOverride);
    final isMagnet = runtimeId == 'magnet';
    if (_dirHasEntries(runtimeDir, ignoreMagnetMeta: isMagnet)) return true;
    if (runtimeId == 'java') {
      final tvboxDir = Directory(p.join(root, 'tvbox_runtime'));
      if (_dirHasEntries(tvboxDir)) return true;
    }
    final cleanBin = (binaryPath ?? '').trim();
    if (cleanBin.isEmpty) return false;
    if (isMagnet &&
        (_isMagnetMetaFile(cleanBin) || !File(cleanBin).existsSync())) {
      return false;
    }
    if (isPathInsideDir(cleanBin, runtimeDir.path)) return true;
    if (runtimeId == 'java' &&
        isPathInsideDir(cleanBin, p.join(root, 'tvbox_runtime'))) {
      return true;
    }
    return false;
  }

  static Future<int> _deleteMagnetArtifactsKeepingMeta(Directory dir) async {
    var removed = 0;
    for (final entry in dir.listSync(followLinks: false)) {
      if (entry is File && _isMagnetMetaFile(entry.path)) continue;
      await entry.delete(recursive: true);
      removed++;
    }
    if (!_dirHasEntries(dir)) {
      await dir.delete(recursive: true);
    }
    return removed;
  }

  static String _configuredBinaryPath(
          String runtimeId, CodeEnvironmentConfig cfg) =>
      switch (runtimeId) {
        'python' => cfg.pythonPath,
        'node' => cfg.nodePath,
        'java' => cfg.javaPath,
        'magnet' => cfg.magnetPath,
        'thunder' => cfg.thunderPath,
        _ => '',
      };

  /// 停止对应守护进程、删除沙箱安装目录并清理关联沙箱配置
  static Future<Map<String, dynamic>> uninstall({
    required String runtimeId,
    Directory? sandboxRootOverride,
    Future<void> Function()? stopMagnetDaemon,
    Future<void> Function()? stopNodeHost,
    Future<CodeEnvironmentConfig> Function()? loadConfig,
    Future<void> Function(CodeEnvironmentConfig)? saveConfig,
    Future<RuntimeEnvItem> Function(String probeId, CodeEnvironmentConfig cfg)?
        reprobe,
  }) async {
    final id = runtimeId.trim();
    if (!uninstallableIds.contains(id)) {
      return {'ok': false, 'runtimeId': id, 'message': '不支持卸载的运行时类型: $id'};
    }
    final root = resolveSandboxRoot(sandboxRootOverride);
    final targetDir = resolveRuntimeDir(id, sandboxRootOverride);
    final tvboxDir = Directory(p.join(root, 'tvbox_runtime'));
    final current = await (loadConfig ?? CodeEnvironmentConfig.load)();
    final managedBinaryPath = _configuredBinaryPath(id, current);
    if (!hasSandboxArtifact(
      id,
      binaryPath: managedBinaryPath,
      sandboxRootOverride: sandboxRootOverride,
    )) {
      final probeId = id == 'thunder' ? 'magnet' : id;
      final item = await (reprobe ??
          (pId, cfg) =>
              RuntimeEnvDetectorService.probeRuntime(pId, config: cfg))(
        probeId,
        current,
      );
      return {
        'ok': true,
        'runtimeId': id,
        'removedCount': 0,
        'item': item.toJson(),
        'message': '未发现应用管理的 $id 安装目录；外部环境和路径配置保持不变',
      };
    }

    if (id == 'magnet') {
      await (stopMagnetDaemon ??
          MagnetLocalDaemonLauncher.instance.stopManagedDaemon)();
    } else if (id == 'node') {
      await (stopNodeHost ?? CatVodNodeHostClient.instance.dispose)();
    }

    var removedCount = 0;
    for (final dir in <Directory>[targetDir, if (id == 'java') tvboxDir]) {
      if (await dir.exists()) {
        try {
          if (id == 'magnet') {
            removedCount += await _deleteMagnetArtifactsKeepingMeta(dir);
          } else {
            await dir.delete(recursive: true);
            removedCount++;
          }
        } catch (e) {
          return {
            'ok': false,
            'runtimeId': id,
            'message': '清理沙箱目录失败，请确认无占用进程后重试: $e',
          };
        }
      }
    }

    var next = current;
    var configCleared = false;
    switch (id) {
      case 'python':
        if (current.pythonPath.trim().isNotEmpty &&
            isPathInsideDir(current.pythonPath, targetDir.path)) {
          next = next.copyWith(pythonPath: '');
          PythonExecutableResolver.setCustomPythonPath('');
          configCleared = true;
        }
        break;
      case 'node':
        if (current.nodePath.trim().isNotEmpty &&
            isPathInsideDir(current.nodePath, targetDir.path)) {
          next = next.copyWith(nodePath: '');
          configCleared = true;
        }
        break;
      case 'java':
        if (current.javaPath.trim().isNotEmpty &&
            (isPathInsideDir(current.javaPath, targetDir.path) ||
                isPathInsideDir(current.javaPath, tvboxDir.path))) {
          next = next.copyWith(javaPath: '');
          configCleared = true;
        }
        break;
      case 'thunder':
        if (current.thunderPath.trim().isNotEmpty &&
            isPathInsideDir(current.thunderPath, targetDir.path)) {
          next = next.copyWith(thunderPath: '');
          configCleared = true;
        }
        break;
      case 'magnet':
        if (current.magnetPath.trim().isNotEmpty &&
            isPathInsideDir(current.magnetPath, targetDir.path)) {
          next = next.copyWith(magnetPath: '');
          configCleared = true;
        }
        break;
    }
    if (configCleared) {
      await (saveConfig ?? CodeEnvironmentConfig.save)(next);
    }

    final probeId = id == 'thunder' ? 'magnet' : id;
    final probed = await (reprobe ??
        (pId, cfg) => RuntimeEnvDetectorService.probeRuntime(pId, config: cfg))(
      probeId,
      next,
    );
    final msg = removedCount > 0 || configCleared
        ? '已卸载 $id 沙箱运行时并清理关联配置'
        : '未发现可删除的 $id 沙箱安装包（系统全局环境不受影响）';
    return {
      'ok': true,
      'runtimeId': id,
      'removedCount': removedCount,
      'item': probed.toJson(),
      'message': msg,
    };
  }
}
