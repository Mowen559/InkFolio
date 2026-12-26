import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/python/python_executable_resolver.dart';
import '../network/http_client.dart';
import 'pc_jar_runtime_bridge.dart';
import '../player/magnet/magnet_manager.dart';
import '../player/magnet/magnet_local_daemon_launcher.dart';
import '../player/magnet/drivers/http_daemon_driver.dart';
import '../workbench/code_environment_config.dart';
import 'magnet_tracker_store.dart';
import 'runtime_env_archive_extractor.dart';
import 'runtime_env_detector_service.dart';
import 'runtime_env_python_helper.dart';
import 'runtime_env_uninstaller.dart';
import 'tvbox_runtime_manifest_helper.dart';

/// 中立沙箱运行时下载、本地包导入与路径配置服务（零内置下载源地址）
class RuntimeEnvInstallerService {
  RuntimeEnvInstallerService._();

  static const Set<String> supportedIds = {'python', 'node', 'java', 'magnet', 'thunder'};
  static final ValueNotifier<RuntimeDownloadProgress?> progressNotifier = ValueNotifier<RuntimeDownloadProgress?>(null);

  static Directory _resolveRuntimeDir(String runtimeId, Directory? overrideRoot) {
    final safeId = supportedIds.contains(runtimeId) ? runtimeId : 'custom';
    final root = overrideRoot?.path ?? EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    return Directory(p.join(root, 'runtimes', safeId));
  }

  /// 从外部传入 URL 下载压缩包或动态库/可执行文件并解压安装到应用沙箱
  static Future<Map<String, dynamic>> downloadAndInstall({
    required String runtimeId,
    required String url,
    Dio? dio,
    Directory? sandboxRootOverride,
    @visibleForTesting String? targetAbiOverride,
  }) async {
    final cleanUrl = url.trim();
    if (!supportedIds.contains(runtimeId)) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '不支持的运行时类型: $runtimeId'};
    }
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '请先填写有效下载地址 (http/https) 或改用“从文件安装”'};
    }
    final targetDir = _resolveRuntimeDir(runtimeId, sandboxRootOverride);
    if (!await targetDir.exists()) await targetDir.create(recursive: true);

    final client = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 30),
            receiveTimeout: const Duration(minutes: 10),
            sendTimeout: const Duration(seconds: 30),
          ),
        );
    final fileName = _deriveFileName(cleanUrl);
    if (runtimeId == 'python' && cleanUrl.toLowerCase().split('?').first.endsWith('.json')) {
      final plat = kIsWeb ? 'web' : Platform.operatingSystem;
      final platKey = RuntimeEnvPythonHelper.resolvePlatformKey(plat, abiHint: targetAbiOverride);
      try {
        final res = await RuntimeEnvPythonHelper.downloadAndInstallFromManifest(
          client: client,
          manifestUrl: cleanUrl,
          targetDir: targetDir,
          platformKey: platKey,
          targetAbiOverride: targetAbiOverride,
          onProgress: (r, t, label, phase) => progressNotifier.value =
              RuntimeDownloadProgress(runtimeId: runtimeId, label: label, receivedBytes: r, totalBytes: t, phase: phase),
        );
        if (res['ok'] == true) {
          final installedPath = '${res['installedPath'] ?? ''}';
          final savedCfg = await _persistRuntimePath(runtimeId, installedPath);
          final probed = await RuntimeEnvDetectorService.probeRuntime(runtimeId, config: savedCfg);
          return {'ok': true, 'runtimeId': runtimeId, 'installedPath': installedPath, 'item': probed.toJson(), 'message': '已从清单安装预装 Python: $installedPath'};
        }
        return res;
      } catch (e) {
        return {'ok': false, 'runtimeId': runtimeId, 'message': '拉取 Python 清单失败: $e'};
      } finally {
        progressNotifier.value = null;
      }
    }
    progressNotifier.value = RuntimeDownloadProgress(runtimeId: runtimeId, label: fileName, receivedBytes: 0, totalBytes: -1, phase: '正在连接');
    try {
      final resp = await client.get<List<int>>(
        cleanUrl,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(minutes: 10),
        ),
        onReceiveProgress: (received, total) {
          progressNotifier.value = RuntimeDownloadProgress(
            runtimeId: runtimeId,
            label: fileName,
            receivedBytes: received,
            totalBytes: total,
            phase: '正在下载',
          );
        },
      );
      final bytes = resp.data;
      if (bytes == null || bytes.isEmpty) {
        return {'ok': false, 'runtimeId': runtimeId, 'message': '下载返回空内容，请检查下载地址或镜像可用性'};
      }
      progressNotifier.value = RuntimeDownloadProgress(
        runtimeId: runtimeId,
        label: fileName,
        receivedBytes: bytes.length,
        totalBytes: bytes.length,
        phase: '正在解压安装',
      );
      final installedPath = await _installBytes(
        runtimeId: runtimeId,
        bytes: bytes,
        fileName: fileName,
        targetDir: targetDir,
        targetAbiOverride: targetAbiOverride,
      );
      final savedCfg = await _persistRuntimePath(runtimeId, installedPath);
      final probed = await RuntimeEnvDetectorService.probeRuntime(runtimeId == 'thunder' ? 'magnet' : runtimeId, config: savedCfg);
      return {
        'ok': true,
        'runtimeId': runtimeId,
        'installedPath': installedPath,
        'item': probed.toJson(),
        'message': '安装成功: $installedPath',
      };
    } catch (e) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '下载或安装失败: $e'};
    } finally {
      progressNotifier.value = null;
    }
  }

  /// 从本机已下载的 `.zip` 压缩包或单文件（`.so` / 可执行程序）导入并配置运行时
  static Future<Map<String, dynamic>> installFromFile({
    required String runtimeId,
    Future<String?> Function()? filePickerOverride,
    Directory? sandboxRootOverride,
    @visibleForTesting String? targetAbiOverride,
  }) async {
    if (!supportedIds.contains(runtimeId)) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '不支持的运行时类型: $runtimeId'};
    }
    String? pickedPath;
    if (filePickerOverride != null) {
      pickedPath = await filePickerOverride();
    } else {
      final res = await FilePicker.pickFiles(
        dialogTitle: '选择 $runtimeId 安装包 (.zip) 或可执行/动态库文件',
        allowMultiple: false,
      );
      pickedPath = res?.files.single.path;
    }
    if (pickedPath == null || pickedPath.trim().isEmpty) {
      return {'ok': false, 'cancelled': true, 'runtimeId': runtimeId, 'message': '已取消选择文件'};
    }
    final src = File(pickedPath.trim());
    if (!await src.exists()) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '选中的文件不存在: $pickedPath'};
    }

    final targetDir = _resolveRuntimeDir(runtimeId, sandboxRootOverride);
    if (!await targetDir.exists()) await targetDir.create(recursive: true);
    try {
      final bytes = await src.readAsBytes();
      final installedPath = await _installBytes(
        runtimeId: runtimeId,
        bytes: bytes,
        fileName: p.basename(src.path),
        targetDir: targetDir,
        targetAbiOverride: targetAbiOverride,
      );
      final savedCfg = await _persistRuntimePath(runtimeId, installedPath);
      final probed = await RuntimeEnvDetectorService.probeRuntime(runtimeId == 'thunder' ? 'magnet' : runtimeId, config: savedCfg);
      return {
        'ok': true,
        'runtimeId': runtimeId,
        'installedPath': installedPath,
        'item': probed.toJson(),
        'message': '从本地文件安装成功: ${p.basename(installedPath)}',
      };
    } catch (e) {
      return {'ok': false, 'runtimeId': runtimeId, 'message': '文件解析或安装失败: $e'};
    }
  }

  /// 手动配置指定运行时的自定义可执行路径或远端/守护服务地址
  static Future<Map<String, dynamic>> setConfig({
    required String runtimeId,
    String? path,
    String? endpoint,
  }) async {
    final current = await CodeEnvironmentConfig.load();
    var next = current;
    final cleanPath = path?.trim();
    final cleanEndpoint = endpoint?.trim();
    switch (runtimeId) {
      case 'python':
        if (cleanPath != null) {
          next = next.copyWith(pythonPath: cleanPath);
          PythonExecutableResolver.setCustomPythonPath(cleanPath);
        }
        break;
      case 'node':
        if (cleanPath != null) next = next.copyWith(nodePath: cleanPath);
        break;
      case 'java':
        if (cleanPath != null) next = next.copyWith(javaPath: cleanPath);
        break;
      case 'thunder':
        if (cleanPath != null) next = next.copyWith(thunderPath: cleanPath);
        break;
      case 'magnet':
        if (cleanPath != null) {
          next = next.copyWith(magnetPath: cleanPath);
          await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
        }
        if (cleanEndpoint != null) {
          next = next.copyWith(magnetEndpoint: cleanEndpoint);
          await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
          for (final driver in MagnetStreamingManager.instance.registeredDrivers) {
            if (driver is HttpDaemonEngineDriver) {
              driver.baseUrl = next.effectiveMagnetEndpoint;
            }
          }
        }
        break;
      default:
        return {'ok': false, 'runtimeId': runtimeId, 'message': '不支持配置的运行时: $runtimeId'};
    }
    await CodeEnvironmentConfig.save(next);
    final probeId = runtimeId == 'thunder' ? 'magnet' : runtimeId;
    final probed = await RuntimeEnvDetectorService.probeRuntime(probeId, config: next);
    return {
      'ok': true,
      'runtimeId': runtimeId,
      'config': next.toJson(),
      'item': probed.toJson(),
      'message': '配置已保存并重新检测',
    };
  }

  static const List<String> _defaultPyDeps = [
    'requests',
    'urllib3',
    'beautifulsoup4',
    'lxml',
    'pyquery',
    'aiohttp',
    'pycryptodome',
  ];

  /// 通过本机或已配置 Python 的 pip 下载并安装缺失爬虫依赖（支持外部传入镜像源）
  static Future<Map<String, dynamic>> installPythonDeps({
    List<String>? packages,
    String? indexUrl,
    EnvCmdRunner? commandRunnerOverride,
    RuntimeEnvItem? probedOverride,
  }) async {
    final probed = probedOverride ?? await RuntimeEnvDetectorService.probePython();
    final exe = probed.binaryPath.trim();
    if (exe.isEmpty) {
      return {
        'ok': false,
        'runtimeId': 'python',
        'message': '当前平台未发现本机 Python 可执行程序，无法执行 pip 安装',
      };
    }
    final rawPkgs = (packages != null && packages.isNotEmpty)
        ? packages
        : (probed.missingItems.isNotEmpty
            ? probed.missingItems.map((m) => RuntimeEnvPythonHelper.pkgAliases[m] ?? m).toList()
            : _defaultPyDeps);
    final targetPkgs = rawPkgs.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (targetPkgs.isEmpty) {
      return {'ok': true, 'runtimeId': 'python', 'installed': const <String>[], 'message': 'Python 常用依赖均已就绪'};
    }
    progressNotifier.value = RuntimeDownloadProgress(
      runtimeId: 'python',
      label: targetPkgs.join(', '),
      receivedBytes: 0,
      totalBytes: -1,
      phase: 'pip 安装依赖',
    );
    try {
      return await RuntimeEnvPythonHelper.installPythonDepsResilient(
        exe: exe,
        targetPkgs: targetPkgs,
        indexUrl: indexUrl,
        runner: (bin, args) => commandRunnerOverride != null ? commandRunnerOverride(bin, args, false) : _runPip(bin, args),
        onRefreshProbe: () async => (await RuntimeEnvDetectorService.probePython()).toJson(),
      );
    } catch (e) {
      return {'ok': false, 'runtimeId': 'python', 'message': '执行 pip 失败: $e'};
    } finally {
      progressNotifier.value = null;
    }
  }

  static Future<({int exitCode, String stdout, String stderr})> _runPip(String exe, List<String> args) async {
    final res = await Process.run(
      exe,
      args,
      runInShell: false,
      environment: PythonExecutableResolver.cleanProcessEnv(),
    ).timeout(const Duration(minutes: 3));
    return (exitCode: res.exitCode, stdout: '${res.stdout}', stderr: '${res.stderr}');
  }

  static Future<Map<String, dynamic>> getTrackers({Directory? sandboxRootOverride}) =>
      MagnetTrackerStore.readTrackers(sandboxRootOverride: sandboxRootOverride);

  static Future<Map<String, dynamic>> saveTrackers({required String rawText, Directory? sandboxRootOverride}) =>
      MagnetTrackerStore.saveTrackers(rawText: rawText, sandboxRootOverride: sandboxRootOverride);

  static Future<Map<String, dynamic>> seedTrackers({required List<String> trackers, Directory? sandboxRootOverride}) =>
      MagnetTrackerStore.seedTrackers(trackers: trackers, sandboxRootOverride: sandboxRootOverride);

  static Future<Map<String, dynamic>> updateTrackers({required String url, Dio? dio, Directory? sandboxRootOverride}) =>
      MagnetTrackerStore.updateTrackers(url: url, dio: dio, sandboxRootOverride: sandboxRootOverride, progressNotifier: progressNotifier);

  static Future<Map<String, dynamic>> copyText(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      return {'ok': false, 'message': '当前没有可复制的地址或内容'};
    }
    await Clipboard.setData(ClipboardData(text: clean));
    return {'ok': true, 'text': clean, 'message': '已复制到剪贴板'};
  }

  static Future<CodeEnvironmentConfig> _persistRuntimePath(String runtimeId, String installedPath) async {
    final current = await CodeEnvironmentConfig.load();
    late final CodeEnvironmentConfig next;
    switch (runtimeId) {
      case 'python':
        PythonExecutableResolver.setCustomPythonPath(installedPath);
        next = current.copyWith(pythonPath: installedPath);
        break;
      case 'node':
        next = current.copyWith(nodePath: installedPath);
        break;
      case 'java':
        next = current.copyWith(javaPath: installedPath);
        break;
      case 'thunder':
        next = current.copyWith(thunderPath: installedPath);
        break;
      case 'magnet':
      default:
        await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
        next = current.copyWith(magnetPath: installedPath);
        break;
    }
    await CodeEnvironmentConfig.save(next);
    return next;
  }

  static Future<String> _installBytes({
    required String runtimeId,
    required List<int> bytes,
    required String fileName,
    required Directory targetDir,
    String? targetAbiOverride,
  }) =>
      RuntimeEnvArchiveExtractor.extractAndPick(
        runtimeId: runtimeId,
        bytes: bytes,
        fileName: fileName,
        targetDir: targetDir,
        targetAbiOverride: targetAbiOverride,
      );

  static Future<Map<String, dynamic>> installFromManifest({
    required Map<String, dynamic> manifest,
    required Map<String, dynamic> component,
    Dio? dio,
    Directory? sandboxRootOverride,
    bool? isIosOverride,
  }) async {
    final root = sandboxRootOverride?.path ?? EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    final id = '${component['id'] ?? ''}'.trim();
    final folder = id.startsWith('tvbox-jvm') ? 'tvbox-jvm' : id;
    final targetDir = Directory(p.join(root, 'tvbox_runtime', folder));
    final client = dio ?? Dio();
    final res = await TvboxRuntimeManifestHelper.installFromMirrors(
      dio: client,
      manifest: manifest,
      component: component,
      targetDir: targetDir,
      isIosPlatform: isIosOverride ?? (!kIsWeb && Platform.isIOS),
    );
    if (res['ok'] == true) PcJarRuntimeBridge.invalidateCaches();
    return res;
  }

  static Future<Map<String, dynamic>> installTvboxManagedBundle({
    Dio? dio,
    Directory? sandboxRootOverride,
    String? manifestUrl,
    String? platformOverride,
  }) async {
    final root = sandboxRootOverride?.path ?? EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    final client = dio ?? AppHttpClient.instance.dio;
    final isDesktop = !kIsWeb && (plat == 'windows' || plat == 'macos' || plat == 'linux');
    final skipJvmIfReady = platformOverride == null &&
        isDesktop &&
        ((await PcJarRuntimeBridge.findManagedJavaExe())?.isNotEmpty == true) &&
        ((await PcJarRuntimeBridge.findManagedDex2Jar())?.isNotEmpty == true);
    progressNotifier.value = const RuntimeDownloadProgress(runtimeId: 'java', label: 'tvbox-runtime-manifest', receivedBytes: 0, totalBytes: -1, phase: '正在拉取运行时清单');
    try {
      final res = await TvboxRuntimeManifestHelper.fetchAndInstallDefaultBundle(
        dio: client,
        runtimeRoot: Directory(p.join(root, 'tvbox_runtime')),
        platform: plat,
        manifestUrl: manifestUrl ?? 'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
        skipJvmIfReady: skipJvmIfReady,
        onProgress: (received, total, label, phase) {
          progressNotifier.value = RuntimeDownloadProgress(
            runtimeId: 'java',
            label: label,
            receivedBytes: received,
            totalBytes: total,
            phase: phase,
          );
        },
      );
      if (res['ok'] == true) {
        PcJarRuntimeBridge.invalidateCaches();
        if (platformOverride == null) {
          final probed = await RuntimeEnvDetectorService.probeJava();
          return {...res, 'item': probed.toJson()};
        }
      }
      return res;
    } finally {
      progressNotifier.value = null;
    }
  }

  static Future<Map<String, dynamic>> installManifestOfflineZip({
    required File zipFile,
    required Map<String, dynamic> component,
    Directory? sandboxRootOverride,
    bool? isIosOverride,
  }) async {
    final root = sandboxRootOverride?.path ?? EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    final id = '${component['id'] ?? ''}'.trim();
    final folder = id.startsWith('tvbox-jvm') ? 'tvbox-jvm' : id;
    final targetDir = Directory(p.join(root, 'tvbox_runtime', folder));
    final res = await TvboxRuntimeManifestHelper.installFromOfflineZip(
      zipFile: zipFile,
      component: component,
      targetDir: targetDir,
      isIosPlatform: isIosOverride ?? (!kIsWeb && Platform.isIOS),
    );
    if (res['ok'] == true) PcJarRuntimeBridge.invalidateCaches();
    return res;
  }

  /// 卸载并清理指定沙盒运行时
  static Future<Map<String, dynamic>> uninstall({
    required String runtimeId,
    Directory? sandboxRootOverride,
  }) =>
      RuntimeEnvUninstaller.uninstall(
        runtimeId: runtimeId,
        sandboxRootOverride: sandboxRootOverride,
      );

  static String _deriveFileName(String url) {
    final uri = Uri.tryParse(url);
    final seg = uri != null && uri.pathSegments.isNotEmpty ? uri.pathSegments.last.trim() : '';
    return seg.isEmpty ? 'runtime_package.zip' : seg;
  }
}
