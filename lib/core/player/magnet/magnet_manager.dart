import 'dart:io';
import 'package:flutter/foundation.dart';
import 'magnet_driver.dart';
import 'magnet_models.dart';
import 'magnet_uri_normalizer.dart';
import 'drivers/thunder_driver.dart';
import 'drivers/http_daemon_driver.dart';
import 'drivers/http_daemon_protocol_adapter.dart';

/// 磁力流媒体解析引擎统一管理器与热插拔注册中心 (MagnetStreamingManager)
///
/// 遵循 SPI 设计模式，支持运行时动态注册、注销与热切换任意流媒体引擎驱动。
/// 上层播放器与 UI 完全面向本管理器与抽象接口编程，与具体底层引擎彻底解耦。
class MagnetStreamingManager {
  MagnetStreamingManager._() {
    _registerBuiltinDrivers();
  }
  static final MagnetStreamingManager instance = MagnetStreamingManager._();

  final Map<String, MagnetStreamingEngineDriver> _drivers = {};
  String? _activeDriverId;
  String? _currentTaskId;

  /// 获取当前活跃的驱动 ID
  String? get activeDriverId => _activeDriverId;

  /// 获取当前正在运行的任务 ID
  String? get currentTaskId => _currentTaskId;

  /// 获取所有已注册的驱动列表
  List<MagnetStreamingEngineDriver> get registeredDrivers => _drivers.values.toList();

  /// 判定 URL 是否属于磁力链、迅雷专用链或电驴直链
  static bool isMagnetOrThunder(String? url) {
    if (url == null || url.trim().isEmpty) return false;
    final lower = url.trim().toLowerCase();
    return lower.startsWith('magnet:?') ||
        lower.startsWith('thunder://') ||
        lower.startsWith('ed2k://');
  }

  /// 注册内置核心驱动
  void _registerBuiltinDrivers() {
    // 1. Android 原生迅雷 JNI 驱动
    registerDriver(ThunderEngineDriver());
    // 2. 通用开源 HTTP 守护进程驱动 (适配 librqbit / Torrest)
    registerDriver(HttpDaemonEngineDriver());

    // 默认优选策略
    if (!kIsWeb && Platform.isAndroid) {
      _activeDriverId = 'thunder';
    } else {
      _activeDriverId = 'http_daemon';
    }
  }

  /// 动态热插拔注册一个新驱动
  void registerDriver(MagnetStreamingEngineDriver driver, {bool setAsDefault = false}) {
    _drivers[driver.id] = driver;
    if (setAsDefault || _activeDriverId == null) {
      _activeDriverId = driver.id;
    }
    debugPrint('[MagnetStreamingManager] Registered driver: ${driver.id} (${driver.name})');
  }

  /// 动态注销驱动
  void unregisterDriver(String driverId) {
    if (_activeDriverId == driverId) {
      _activeDriverId = null;
    }
    final driver = _drivers.remove(driverId);
    driver?.dispose();
    debugPrint('[MagnetStreamingManager] Unregistered driver: $driverId');
  }

  /// 获取当前宿主平台环境支持的驱动列表
  List<MagnetStreamingEngineDriver> getSupportedDrivers() {
    return _drivers.values.where((d) => d.isSupported).toList();
  }

  /// 异步获取当前已就绪可用的驱动列表 (通过 isAvailable 探活)
  Future<List<MagnetStreamingEngineDriver>> getAvailableDrivers() async {
    final supported = getSupportedDrivers();
    final List<MagnetStreamingEngineDriver> available = [];
    for (final driver in supported) {
      if (await driver.isAvailable()) {
        available.add(driver);
      }
    }
    return available;
  }

  /// 运行时动态热切换活跃驱动
  Future<bool> switchDriver(String driverId) async {
    if (!_drivers.containsKey(driverId)) {
      debugPrint('[MagnetStreamingManager] Driver not found: $driverId');
      return false;
    }
    final target = _drivers[driverId]!;
    if (!target.isSupported) {
      debugPrint('[MagnetStreamingManager] Driver not supported on this platform: $driverId');
      return false;
    }
    _activeDriverId = driverId;
    debugPrint('[MagnetStreamingManager] Switched active driver to: $driverId');
    return true;
  }

  /// 获取当前激活的驱动（若未指定或不可用，自动平滑优选首个支持的驱动）
  MagnetStreamingEngineDriver? get activeDriver {
    if (_activeDriverId != null && _drivers.containsKey(_activeDriverId)) {
      final current = _drivers[_activeDriverId]!;
      if (current.isSupported) return current;
    }
    final supported = getSupportedDrivers();
    if (supported.isNotEmpty) {
      _activeDriverId = supported.first.id;
      return supported.first;
    }
    return null;
  }

  /// 解析磁力链接或种子为元数据（主引擎失败/超时时自动尝试其它已就绪可用引擎）
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    final primary = activeDriver;
    if (primary == null) {
      debugPrint('[MagnetStreamingManager] No supported driver available for parseMagnet');
      return null;
    }

    final candidates = <MagnetStreamingEngineDriver>[
      primary,
      ...getSupportedDrivers().where((d) => d.id != primary.id),
    ];

    for (var i = 0; i < candidates.length; i++) {
      final driver = candidates[i];
      try {
        if (i > 0 && !await driver.isAvailable()) continue;
        await driver.init();
        final preparedUrl = await MagnetUriNormalizer.prepareForDriver(url, driverId: driver.id);
        final res = await driver.parseMagnet(preparedUrl);
        if (res != null && res.files.isNotEmpty) {
          if (i > 0) {
            debugPrint('[MagnetStreamingManager] parseMagnet fallback switched ${primary.id} -> ${driver.id}');
            _activeDriverId = driver.id;
          }
          return res;
        }
      } catch (e) {
        debugPrint('[MagnetStreamingManager] parseMagnet error with driver ${driver.id}: $e');
      }
    }
    return null;
  }

  /// 启动指定文件索引的边下边播任务，返回本地 HTTP 播放流地址
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex) async {
    final driver = activeDriver;
    if (driver == null) {
      debugPrint('[MagnetStreamingManager] No supported driver available for startStreaming');
      return null;
    }
    try {
      final result = await driver.startStreaming(torrentPathOrUrl, fileIndex);
      if (result != null) {
        _currentTaskId = result.taskId;
      }
      return result;
    } catch (e) {
      debugPrint('[MagnetStreamingManager] startStreaming error: $e');
      return null;
    }
  }

  /// 查询实时下载速率与状态
  Future<MagnetTaskProgress> getTaskInfo({String? taskId, int? fileIndex}) async {
    final driver = activeDriver;
    if (driver == null) {
      return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
    }
    final tid = taskId ?? _currentTaskId ?? '';
    return await driver.getTaskInfo(tid, fileIndex: fileIndex);
  }

  /// 退出播放器时按媒体源类型清理：直链磁力整包停止；Torrest 单文件 HTTP 流则停下对应 fileIndex 而不删种子列表
  Future<bool> stopStreamForUrl(String? videoUrl) async {
    final raw = videoUrl?.trim() ?? '';
    if (raw.isEmpty) return false;
    if (isMagnetOrThunder(raw)) {
      return stopTask();
    }
    if (raw.contains('/torrents/') && raw.contains('/files/') && raw.contains('/serve')) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      try {
        return await HttpDaemonProtocolAdapter.stopTorrestFileByServeUrl(client, raw);
      } finally {
        client.close(force: true);
      }
    }
    return false;
  }

  /// 停止下载任务并释放资源（强幂等性）
  Future<bool> stopTask([String? taskId]) async {
    final tid = taskId ?? _currentTaskId ?? '';
    if (tid.isEmpty || tid == '-1' || tid == '0') return true;

    final driver = activeDriver;
    if (driver == null) return true;

    final res = await driver.stopTask(tid);
    if (tid == _currentTaskId) {
      _currentTaskId = null;
    }
    return res;
  }

  /// 重置管理器所有驱动与资源
  Future<void> disposeAll() async {
    for (final d in _drivers.values) {
      await d.dispose();
    }
    _drivers.clear();
    _activeDriverId = null;
    _currentTaskId = null;
    _registerBuiltinDrivers();
  }
}
