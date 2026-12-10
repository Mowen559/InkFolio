import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../config/app_directory_resolver.dart';
import '../../toolkits/magnet_tracker_store.dart';
import '../../workbench/code_environment_config.dart';

enum MagnetBinaryKind { rqbit, torrest, generic }

typedef MagnetProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
});

/// 桌面端本地磁力守护进程自动拉起与保活管理（rqbit / torrest）
class MagnetLocalDaemonLauncher {
  MagnetLocalDaemonLauncher._();

  static final MagnetLocalDaemonLauncher instance = MagnetLocalDaemonLauncher._();

  Process? _managedProcess;
  String? _managedExecutable;
  Future<bool>? _inFlightLaunch;

  @visibleForTesting
  MagnetProcessStarter? debugProcessStarter;

  static MagnetBinaryKind detectBinaryKind(String executablePath) {
    final name = p.basename(executablePath).toLowerCase();
    if (name.contains('rqbit')) return MagnetBinaryKind.rqbit;
    if (name.contains('torrest')) return MagnetBinaryKind.torrest;
    return MagnetBinaryKind.generic;
  }

  static bool isLoopbackEndpoint(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null || uri.host.trim().isEmpty) return false;
    final h = uri.host.trim().toLowerCase();
    return h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '0.0.0.0';
  }

  static ({String host, int port}) parseHostPort(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    final rawHost = (uri?.host ?? '').trim();
    final host = (rawHost.isEmpty || rawHost == '0.0.0.0') ? '127.0.0.1' : rawHost;
    final port = (uri != null && uri.hasPort && uri.port > 0) ? uri.port : 3030;
    return (host: host, port: port);
  }

  static List<String> buildLaunchArguments({
    required MagnetBinaryKind kind,
    required String host,
    required int port,
    required String downloadDir,
    String? torrestSettingsPath,
  }) {
    return switch (kind) {
      MagnetBinaryKind.rqbit => ['server', 'start', downloadDir, '--http-api-listen-addr', '$host:$port'],
      MagnetBinaryKind.torrest => [
          '-port',
          '$port',
          if (torrestSettingsPath != null && torrestSettingsPath.isNotEmpty) ...['-settings', torrestSettingsPath],
        ],
      MagnetBinaryKind.generic => ['--port', '$port'],
    };
  }

  /// 查找本机已安装的磁力守护二进制（优先使用显式配置路径）
  static Future<String?> resolveLocalBinary({
    CodeEnvironmentConfig? config,
    String? platformOverride,
    Directory? supportDirOverride,
  }) async {
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat != 'windows' && plat != 'macos' && plat != 'linux') return null;
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final configured = cfg.magnetPath.trim();
    if (configured.isNotEmpty && File(configured).existsSync()) {
      return configured;
    }
    final supportDir = supportDirOverride ?? await AppDirectoryResolver.resolveSupportDirectory();
    final runtimeDir = Directory(p.join(supportDir.path, 'deepcloud_hiker_files', 'runtimes', 'magnet'));
    if (await runtimeDir.exists()) {
      const candidates = ['torrest.exe', 'torrest', 'rqbit.exe', 'librqbit.exe', 'librqbit', 'rqbit'];
      await for (final entity in runtimeDir.list(recursive: true, followLinks: false)) {
        if (entity is File && candidates.contains(p.basename(entity.path).toLowerCase())) {
          return entity.path;
        }
      }
    }
    return null;
  }

  Future<bool> ensureRunning({
    CodeEnvironmentConfig? config,
    required Future<bool> Function(String endpoint) healthProbe,
    Duration pollTimeout = const Duration(seconds: 6),
    Duration pollInterval = const Duration(milliseconds: 250),
    String? platformOverride,
    Directory? cacheDirOverride,
    Directory? supportDirOverride,
  }) async {
    final pending = _inFlightLaunch;
    if (pending != null) return pending;

    final task = _doEnsureRunning(
      config: config,
      healthProbe: healthProbe,
      pollTimeout: pollTimeout,
      pollInterval: pollInterval,
      platformOverride: platformOverride,
      cacheDirOverride: cacheDirOverride,
      supportDirOverride: supportDirOverride,
    );
    _inFlightLaunch = task;
    try {
      return await task;
    } finally {
      if (identical(_inFlightLaunch, task)) _inFlightLaunch = null;
    }
  }

  Future<bool> _doEnsureRunning({
    CodeEnvironmentConfig? config,
    required Future<bool> Function(String endpoint) healthProbe,
    required Duration pollTimeout,
    required Duration pollInterval,
    String? platformOverride,
    Directory? cacheDirOverride,
    Directory? supportDirOverride,
  }) async {
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat != 'windows' && plat != 'macos' && plat != 'linux') return false;
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final endpoint = cfg.effectiveMagnetEndpoint;
    if (!isLoopbackEndpoint(endpoint)) return false;
    if (await healthProbe(endpoint)) return true;

    final exePath = await resolveLocalBinary(
      config: cfg,
      platformOverride: plat,
      supportDirOverride: supportDirOverride,
    );
    if (exePath == null || exePath.isEmpty) return false;

    final cacheDir = cacheDirOverride ?? await AppDirectoryResolver.resolveCacheDirectory();
    final supportDir = supportDirOverride ?? await AppDirectoryResolver.resolveSupportDirectory();
    final downloadDir = Directory(p.join(cacheDir.path, 'magnet_downloads'));
    final runtimeDir = Directory(p.join(supportDir.path, 'deepcloud_hiker_files', 'runtimes', 'magnet'));
    await downloadDir.create(recursive: true);
    await runtimeDir.create(recursive: true);

    final kind = detectBinaryKind(exePath);
    final hp = parseHostPort(endpoint);
    String? torrestSettingsPath;
    if (kind == MagnetBinaryKind.torrest) {
      torrestSettingsPath = await _prepareTorrestSettings(runtimeDir, downloadDir.path);
    }
    await _ensureTrackerNotice(runtimeDir, supportDirOverride: supportDir);

    final args = buildLaunchArguments(
      kind: kind,
      host: hp.host,
      port: hp.port,
      downloadDir: downloadDir.path,
      torrestSettingsPath: torrestSettingsPath,
    );

    await stopManagedDaemon();
    var exitedEarly = false;
    try {
      final starter = debugProcessStarter ??
          (exe, launchArgs, {workingDirectory}) => Process.start(
                exe,
                launchArgs,
                workingDirectory: workingDirectory,
                mode: ProcessStartMode.normal,
              );
      final proc = await starter(exePath, args, workingDirectory: File(exePath).parent.path);
      _managedProcess = proc;
      _managedExecutable = exePath;
      proc.stdout.drain<void>().catchError((_) {});
      proc.stderr.drain<void>().catchError((_) {});
      unawaited(proc.exitCode.then((_) {
        exitedEarly = true;
        if (identical(_managedProcess, proc)) _managedProcess = null;
      }));
    } catch (e) {
      debugPrint('[MagnetLocalDaemonLauncher] Failed to start $exePath: $e');
      return false;
    }

    final deadline = DateTime.now().add(pollTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (exitedEarly) return false;
      if (await healthProbe(endpoint)) return true;
      await Future.delayed(pollInterval);
    }
    return healthProbe(endpoint);
  }

  static Future<String> _prepareTorrestSettings(Directory runtimeDir, String downloadDir) async {
    final file = File(p.join(runtimeDir.path, 'settings.json'));
    Map<String, dynamic> settings = {};
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) settings = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    if ('${settings['download_path'] ?? ''}'.trim().isEmpty) {
      settings['download_path'] = downloadDir;
    }
    final defaultTorrentsDir = p.join('${settings['download_path']}', 'torrents');
    if ('${settings['torrents_path'] ?? ''}'.trim().isEmpty) {
      settings['torrents_path'] = defaultTorrentsDir;
    }
    settings.putIfAbsent('buffer_size', () => 6291456);
    settings.putIfAbsent('active_dht_limit', () => 200);
    await Directory('${settings['download_path']}').create(recursive: true);
    await Directory('${settings['torrents_path']}').create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(settings), flush: true);
    return file.path;
  }

  static Future<void> _ensureTrackerNotice(Directory runtimeDir, {Directory? supportDirOverride}) async {
    try {
      await MagnetTrackerStore.readTrackers(sandboxRootOverride: supportDirOverride);
    } catch (_) {}
  }

  Future<void> stopManagedDaemon() async {
    final proc = _managedProcess;
    _managedProcess = null;
    _managedExecutable = null;
    if (proc != null) {
      try {
        proc.kill();
      } catch (_) {}
    }
  }

  String? get managedExecutable => _managedExecutable;
}
