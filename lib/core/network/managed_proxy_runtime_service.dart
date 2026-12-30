import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../player/local_media_proxy_router.dart';
import 'managed_proxy_installer.dart';
import 'managed_proxy_profile_store.dart';
import 'managed_proxy_system_helper.dart';
import 'proxy_engine_adapter.dart';
import 'webview_proxy_bridge.dart';

/// 中立受管代理内核生命周期服务（支持可插拔 `ProxyEngineAdapter`、插件所有权租约、崩溃恢复与启动自启）
class ManagedProxyRuntimeService extends ChangeNotifier {
  ManagedProxyRuntimeService._();
  static final ManagedProxyRuntimeService instance = ManagedProxyRuntimeService._();

  static const int _maxLogs = 120;

  Process? _process;
  int? _mixedPort;
  int? _controllerPort;
  String _secret = '';
  String _engineId = 'mihomo';
  String? _activeOwnerProviderId;
  String _clashMode = 'rule';
  String _appRoutingMode = 'smart'; // 'smart' | 'force_proxy' | 'direct'
  bool _systemProxyEnabled = false;
  bool _autoStartOnLaunch = false;
  SystemProxySnapshot? _systemProxySnapshot;
  bool _downloading = false;
  double? _downloadProgress;
  bool _lifecycleAttached = false;
  AppLifecycleListener? _lifecycleListener;
  String? _lastError;
  String? _installedSha256;
  String? _installedVersion;
  final List<String> _logs = <String>[];
  Directory? _rootDirOverride;
  late final ManagedProxyProfileStore profileStore =
      ManagedProxyProfileStore(rootDirProvider: () => managedRootDir);

  bool get isSupportedDesktop => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  bool get isRunning => _process != null && _mixedPort != null;
  int? get mixedPort => _mixedPort;
  String get engineId => _engineId;
  String? get activeOwnerProviderId => _activeOwnerProviderId;
  String get clashMode => _clashMode;
  String get appRoutingMode => _appRoutingMode;
  bool get systemProxyEnabled => _systemProxyEnabled;
  bool get autoStartOnLaunch => _autoStartOnLaunch;
  String? get lastError => _lastError;

  ProxyEngineAdapter get activeAdapter => ProxyEngineRegistry.instance.resolve(_engineId);

  Directory get managedRootDir {
    if (_rootDirOverride != null) return _rootDirOverride!;
    final base = EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    return Directory(p.join(base, 'managed_runtimes', _engineId));
  }

  File get binaryFile => File(p.join(managedRootDir.path, activeAdapter.binaryFileName(isWindows: Platform.isWindows)));
  File get configFile => File(p.join(managedRootDir.path, activeAdapter.configFileName));
  File get _lastRawConfigFile => File(p.join(managedRootDir.path, 'last_raw_config.dat'));

  @visibleForTesting
  void configureRootForTest(Directory? dir) => _rootDirOverride = dir;
  @visibleForTesting
  void resetOwnershipForTest() { _activeOwnerProviderId = null; _engineId = 'mihomo'; }
  @visibleForTesting
  void setRunningForOwnershipTest({required String ownerProviderId}) => _activeOwnerProviderId = ownerProviderId;
  @visibleForTesting
  void detachLifecycleForTest() { _lifecycleListener?.dispose(); _lifecycleListener = null; _lifecycleAttached = false; }

  void _appendLog(String line) {
    final clean = ManagedProxySystemHelper.redactLogLine(line, _secret);
    if (clean.isEmpty) return;
    _logs.add('[${DateTime.now().toIso8601String().substring(11, 19)}] $clean');
    if (_logs.length > _maxLogs) _logs.removeRange(0, _logs.length - _maxLogs);
  }

  List<String> getLogs({int limit = 80}) {
    final cap = limit.clamp(1, _maxLogs);
    return _logs.length <= cap ? List<String>.from(_logs) : _logs.sublist(_logs.length - cap);
  }

  static String _randomSecret() {
    final rng = Random.secure();
    return List.generate(32, (_) => rng.nextInt(16).toRadixString(16)).join();
  }

  Map<String, dynamic>? _checkOwnership(String? callerProviderId, {bool takeOver = false}) {
    final caller = (callerProviderId ?? '').trim();
    final owner = (_activeOwnerProviderId ?? '').trim();
    if (caller.isEmpty || owner.isEmpty || caller == owner || takeOver) return null;
    return {
      'ok': false,
      'code': 'OWNERSHIP_CONFLICT',
      'ownerProviderId': owner,
      'message': '受管代理当前正由插件 [$owner] 托管，传入 takeOver: true 才可接管',
    };
  }

  void attachLifecycleHooks() {
    if (_lifecycleAttached || !isSupportedDesktop) return;
    _lifecycleAttached = true;
    unawaited(_initStartupLifecycle());
    try {
      _lifecycleListener = AppLifecycleListener(
        onExitRequested: () async {
          await _persistRuntimeState(wasRunning: isRunning);
          await stop(preserveWasRunning: true);
          return AppExitResponse.exit;
        },
      );
    } catch (_) {}
  }

  Future<void> _initStartupLifecycle() async {
    await recoverStaleSystemProxyOnStartup();
    final saved = await profileStore.readRuntimeState();
    _autoStartOnLaunch = saved['autoStartOnLaunch'] == true;
    if (saved['engineId'] is String && (saved['engineId'] as String).isNotEmpty) {
      _engineId = saved['engineId'] as String;
    }
    notifyListeners();
    if (_autoStartOnLaunch && saved['wasRunning'] == true) {
      await restoreLastConfigIfAvailable();
    }
  }

  Future<void> recoverStaleSystemProxyOnStartup() async {
    if (isRunning) return;
    if (await ManagedProxyInstaller.recoverStaleWindowsProxy(profileStore)) {
      _appendLog('已自动恢复上次异常退出残留的系统代理设置');
    }
  }

  Future<Map<String, dynamic>> restoreLastConfigIfAvailable() async {
    if (!await binaryFile.exists() || !await _lastRawConfigFile.exists()) {
      return {'ok': false, 'message': '暂无可恢复的上次代理配置'};
    }
    final saved = await profileStore.readRuntimeState();
    final raw = await _lastRawConfigFile.readAsString();
    return start(
      rawYaml: raw,
      engineId: saved['engineId']?.toString(),
      ownerProviderId: saved['ownerProviderId']?.toString(),
      clashMode: '${saved['clashMode'] ?? _clashMode}',
      appRoutingMode: '${saved['appRoutingMode'] ?? _appRoutingMode}',
      enableSystemProxy: saved['systemProxyEnabled'] == true,
      takeOver: true,
    );
  }

  Future<void> _persistRuntimeState({required bool wasRunning}) async {
    await profileStore.saveRuntimeState({
      'autoStartOnLaunch': _autoStartOnLaunch,
      'wasRunning': wasRunning,
      'engineId': _engineId,
      'ownerProviderId': _activeOwnerProviderId ?? '',
      'clashMode': _clashMode,
      'appRoutingMode': _appRoutingMode,
      'systemProxyEnabled': _systemProxyEnabled,
    });
  }

  Map<String, dynamic> buildStatusSnapshot({bool? installedOverride}) {
    final installed = installedOverride ?? (isSupportedDesktop && binaryFile.existsSync());
    return {
      'supported': isSupportedDesktop,
      'platform': Platform.operatingSystem,
      'engineId': _engineId,
      'engineDisplayName': activeAdapter.displayName,
      'availableEngines': ProxyEngineRegistry.instance.listDescriptors(),
      'ownerProviderId': _activeOwnerProviderId ?? '',
      'installed': installed,
      'binaryPath': installed ? binaryFile.path : '',
      'version': _installedVersion ?? '',
      'sha256': _installedSha256 ?? '',
      'running': isRunning,
      'mixedPort': _mixedPort,
      'clashMode': _clashMode,
      'appRoutingMode': _appRoutingMode,
      'systemProxyEnabled': _systemProxyEnabled,
      'autoStartOnLaunch': _autoStartOnLaunch,
      'webViewProxyMode': WebViewProxyBridge.instance.describeMode(
        runtimeRunning: isRunning,
        systemProxyEnabled: _systemProxyEnabled,
      ),
      'downloading': _downloading,
      'downloadProgress': _downloadProgress,
      'lastError': _lastError ?? '',
    };
  }

  Future<Map<String, dynamic>> getStatus() async {
    final installed = isSupportedDesktop && await binaryFile.exists();
    return buildStatusSnapshot(installedOverride: installed);
  }

  Future<Map<String, dynamic>> setAutoStart(bool enabled) async {
    _autoStartOnLaunch = enabled;
    await _persistRuntimeState(wasRunning: isRunning);
    notifyListeners();
    return {'ok': true, 'data': await getStatus()};
  }

  Future<Map<String, dynamic>> importLocalBinary(
    String filePath, {String? expectedSha256, String? engineId, String? ownerProviderId, bool takeOver = false}
  ) async {
    if (!isSupportedDesktop) return {'ok': false, 'message': '当前平台暂不支持桌面受管代理内核'};
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (engineId != null && engineId.trim().isNotEmpty) _engineId = ProxyEngineRegistry.instance.resolve(engineId).engineId;
    try {
      if (isRunning) await stop();
      final res = await ManagedProxyInstaller.importFromLocal(
        sourceFile: File(filePath), targetDir: managedRootDir, expectedSha256: expectedSha256,
      );
      _installedSha256 = res.sha256Hex; _installedVersion = res.version; _lastError = null;
      _appendLog('已导入代理内核: ${p.basename(filePath)} (${_installedVersion ?? _engineId})');
      notifyListeners();
      return {'ok': true, 'data': await getStatus()};
    } catch (e) {
      _lastError = '$e'; _appendLog('导入内核失败: $e'); notifyListeners();
      return {'ok': false, 'message': '导入内核失败: $e'};
    }
  }

  Future<Map<String, dynamic>> downloadRuntime({
    String? downloadUrl, String? expectedSha256, Map<String, dynamic>? manifest,
    String? engineId, String? ownerProviderId, bool takeOver = false,
  }) async {
    if (!isSupportedDesktop) return {'ok': false, 'message': '当前平台暂不支持下载桌面代理内核'};
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (_downloading) return {'ok': false, 'message': '代理内核正在下载中，请勿重复点击'};
    final targetEngine = engineId ?? manifest?['engine']?.toString();
    if (targetEngine != null && targetEngine.trim().isNotEmpty) _engineId = ProxyEngineRegistry.instance.resolve(targetEngine).engineId;
    _downloading = true; _downloadProgress = 0.0; notifyListeners();
    try {
      if (isRunning) await stop();
      final res = await ManagedProxyInstaller.downloadAndInstall(
        adapter: activeAdapter, targetDir: managedRootDir, downloadUrl: downloadUrl,
        expectedSha256: expectedSha256, manifest: manifest, onLog: _appendLog,
        onProgress: (prog) { _downloadProgress = prog; notifyListeners(); },
      );
      _installedSha256 = res.sha256Hex; _installedVersion = res.version; _lastError = null;
      _appendLog('代理内核安装完成: ${_installedVersion ?? _engineId}');
      return {'ok': true, 'data': await getStatus()};
    } catch (e) {
      _lastError = '$e'; _appendLog('下载代理内核失败: $e');
      return {'ok': false, 'message': '下载内核失败: $e（也可手动下载后点击「导入本地内核」）'};
    } finally {
      _downloading = false; _downloadProgress = null; notifyListeners();
    }
  }

  Future<Map<String, dynamic>> uninstallRuntime({String? ownerProviderId, bool takeOver = false}) async {
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    await stop();
    try {
      if (await binaryFile.exists()) await binaryFile.delete();
      if (await configFile.exists()) await configFile.delete();
      _installedSha256 = null;
      _installedVersion = null;
      _lastError = null;
      _appendLog('已卸载受管代理内核（保留已保存的订阅配置）');
      notifyListeners();
      return {'ok': true, 'data': await getStatus()};
    } catch (e) {
      return {'ok': false, 'message': '卸载失败: $e'};
    }
  }

  Future<Map<String, dynamic>> start({
    required String rawYaml,
    String? engineId,
    String? ownerProviderId,
    bool takeOver = false,
    String clashMode = 'rule',
    String appRoutingMode = 'smart',
    bool enableSystemProxy = false,
  }) async {
    if (!isSupportedDesktop) return {'ok': false, 'message': '当前平台暂不支持启动桌面代理内核'};
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (engineId != null && engineId.trim().isNotEmpty) _engineId = ProxyEngineRegistry.instance.resolve(engineId).engineId;
    if (!await binaryFile.exists()) return {'ok': false, 'message': '尚未安装 $_engineId 代理内核，请先下载或导入本地内核'};
    if (rawYaml.trim().isEmpty) return {'ok': false, 'message': '代理配置不能为空'};
    await stop();

    try {
      final mixed = await ManagedProxySystemHelper.allocateFreeLoopbackPort();
      final ctrl = await ManagedProxySystemHelper.allocateFreeLoopbackPort();
      final secret = _randomSecret();
      final safeClashMode = ManagedProxySystemHelper.allowedModes.contains(clashMode.toLowerCase()) ? clashMode.toLowerCase() : 'rule';
      final sanitized = activeAdapter.sanitizeConfig(
        rawConfig: rawYaml, mixedPort: mixed, controllerPort: ctrl, secret: secret, mode: safeClashMode,
      );
      await managedRootDir.create(recursive: true);
      await configFile.writeAsString(sanitized, flush: true);
      await _lastRawConfigFile.writeAsString(rawYaml, flush: true);

      _secret = secret;
      _mixedPort = mixed;
      _controllerPort = ctrl;
      _clashMode = safeClashMode;
      _appRoutingMode = _normalizeAppRoutingMode(appRoutingMode);
      _activeOwnerProviderId = (ownerProviderId ?? '').trim().isEmpty ? _activeOwnerProviderId : ownerProviderId!.trim();
      _lastError = null;

      final proc = await Process.start(
        binaryFile.path,
        activeAdapter.buildLaunchArgs(rootDir: managedRootDir, configFile: configFile),
        workingDirectory: managedRootDir.path,
      );
      _process = proc;
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_appendLog);
      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_appendLog);
      unawaited(proc.exitCode.then((code) {
        if (!identical(_process, proc)) return;
        _appendLog('代理内核已退出 (exitCode=$code)，已自动回退应用内直连/系统代理');
        unawaited(_cleanupAfterStop(unexpectedExitCode: code));
      }));

      final ready = await _waitForControllerReady();
      if (!ready) {
        await stop();
        _lastError = '代理内核启动超时或配置文件存在语法错误，请查看内核日志';
        notifyListeners();
        return {'ok': false, 'message': _lastError!, 'logs': getLogs(limit: 20)};
      }

      _syncRouterOverride();
      unawaited(WebViewProxyBridge.instance.applyLoopbackProxy(mixed));
      if (enableSystemProxy) await setSystemProxyEnabled(true);
      await _persistRuntimeState(wasRunning: true);
      _appendLog('代理内核就绪 ($_engineId)：127.0.0.1:$mixed（应用路由=$_appRoutingMode，规则=$_clashMode）');
      notifyListeners();
      return {'ok': true, 'data': await getStatus()};
    } catch (e) {
      await stop();
      _lastError = '$e';
      notifyListeners();
      return {'ok': false, 'message': '启动代理内核失败: $e'};
    }
  }

  Future<Map<String, dynamic>> applyConfig({
    required String rawYaml,
    String? clashMode,
    String? ownerProviderId,
    bool takeOver = false,
  }) async {
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (!isRunning || _mixedPort == null || _controllerPort == null) {
      return start(
        rawYaml: rawYaml, ownerProviderId: ownerProviderId, takeOver: takeOver,
        clashMode: clashMode ?? _clashMode, appRoutingMode: _appRoutingMode, enableSystemProxy: _systemProxyEnabled,
      );
    }
    try {
      final mode = clashMode ?? _clashMode;
      final sanitized = activeAdapter.sanitizeConfig(
        rawConfig: rawYaml, mixedPort: _mixedPort!, controllerPort: _controllerPort!, secret: _secret, mode: mode,
      );
      await configFile.writeAsString(sanitized, flush: true);
      await _lastRawConfigFile.writeAsString(rawYaml, flush: true);
      final res = await controllerRequest(method: 'PUT', path: '/configs?force=true', body: {'path': configFile.path, 'payload': ''});
      if (res['ok'] == true) {
        _clashMode = mode;
        _appendLog('代理配置热重载成功');
        notifyListeners();
      }
      return res;
    } catch (e) {
      return {'ok': false, 'message': '热重载失败: $e'};
    }
  }

  Future<Map<String, dynamic>> setRoutingMode({String? appRoutingMode, String? clashMode, String? ownerProviderId, bool takeOver = false}) async {
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (appRoutingMode != null && appRoutingMode.trim().isNotEmpty) {
      _appRoutingMode = _normalizeAppRoutingMode(appRoutingMode);
      _syncRouterOverride();
    }
    if (clashMode != null && ManagedProxySystemHelper.allowedModes.contains(clashMode.trim().toLowerCase())) {
      final next = clashMode.trim().toLowerCase();
      _clashMode = next;
      if (isRunning) await controllerRequest(method: 'PATCH', path: '/configs', body: {'mode': next});
    }
    await _persistRuntimeState(wasRunning: isRunning);
    notifyListeners();
    return {'ok': true, 'data': await getStatus()};
  }

  Future<Map<String, dynamic>> setSystemProxyEnabled(bool enabled, {String? ownerProviderId, bool takeOver = false}) async {
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    if (enabled && (!isRunning || _mixedPort == null)) return {'ok': false, 'message': '请先启动代理内核再开启系统代理'};
    final r = await ManagedProxyInstaller.toggleWindowsSystemProxy(
      enable: enabled, mixedPort: _mixedPort, currentSnapshot: _systemProxySnapshot, store: profileStore,
    );
    _systemProxySnapshot = r.snapshot;
    _systemProxyEnabled = r.enabled;
    await _persistRuntimeState(wasRunning: isRunning);
    notifyListeners();
    return {'ok': r.ok, 'data': await getStatus(), if (r.error != null) 'message': r.error};
  }

  Future<Map<String, dynamic>> stop({String? ownerProviderId, bool takeOver = false, bool preserveWasRunning = false}) async {
    final conflict = _checkOwnership(ownerProviderId, takeOver: takeOver);
    if (conflict != null) return conflict;
    final proc = _process;
    _process = null;
    if (proc != null) { try { proc.kill(); } catch (_) {} }
    await _cleanupAfterStop(preserveWasRunning: preserveWasRunning);
    return {'ok': true, 'data': await getStatus()};
  }

  Future<void> _cleanupAfterStop({int? unexpectedExitCode, bool preserveWasRunning = false}) async {
    _process = null;
    _mixedPort = null;
    _controllerPort = null;
    _secret = '';
    _activeOwnerProviderId = null;
    LocalMediaProxyRouter.instance.setManagedProxyOverride(null);
    unawaited(WebViewProxyBridge.instance.clearProxy());
    if (_systemProxyEnabled) {
      await ManagedProxySystemHelper.applyWindowsSystemProxy(enable: false, restoreSnapshot: _systemProxySnapshot);
      await profileStore.clearSystemProxySnapshot();
      _systemProxySnapshot = null;
      _systemProxyEnabled = false;
    }
    if (unexpectedExitCode != null && unexpectedExitCode != 0) _lastError = '代理内核异常退出 (code=$unexpectedExitCode)';
    if (!preserveWasRunning) await _persistRuntimeState(wasRunning: false);
    notifyListeners();
  }

  void _syncRouterOverride() {
    if (!isRunning || _mixedPort == null || _appRoutingMode == 'direct') {
      LocalMediaProxyRouter.instance.setManagedProxyOverride(null);
      return;
    }
    LocalMediaProxyRouter.instance.setManagedProxyOverride('PROXY 127.0.0.1:$_mixedPort', routingMode: _appRoutingMode);
  }

  static String _normalizeAppRoutingMode(String raw) {
    final clean = raw.trim().toLowerCase();
    return (clean == 'force_proxy' || clean == 'direct' || clean == 'smart') ? clean : 'smart';
  }

  Future<bool> _waitForControllerReady() async {
    for (int i = 0; i < 25; i++) {
      if (_process == null || _controllerPort == null) return false;
      final res = await controllerRequest(method: 'GET', path: activeAdapter.healthCheckPath);
      if (res['ok'] == true) {
        final v = res['data'] is Map ? (res['data'] as Map)['version']?.toString() : null;
        if (v != null && v.isNotEmpty) _installedVersion = v;
        return true;
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<Map<String, dynamic>> controllerRequest({required String method, required String path, dynamic body}) async {
    if (!isRunning || _controllerPort == null) return {'ok': false, 'message': '代理内核未运行'};
    if (!activeAdapter.isAllowedControllerPath(path)) return {'ok': false, 'message': '控制器路径不在安全白名单内: $path'};
    return ManagedProxySystemHelper.forwardControllerRequest(
      controllerPort: _controllerPort!, secret: _secret, method: method, path: path, body: body,
    );
  }
}
