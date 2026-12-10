import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../../workbench/code_environment_config.dart';
import '../magnet_driver.dart';
import '../magnet_local_daemon_launcher.dart';
import '../magnet_models.dart';
import 'http_daemon_protocol_adapter.dart';

/// 通用现代开源 HTTP 守护进程驱动 (HttpDaemonEngineDriver)
///
/// 适配 librqbit (Rust)、Torrest (Go/libtorrent) 与自定义兼容守护进程。
/// 桌面端支持根据本地配置的路径自动拉起守护进程并自动适配 REST 协议方言。
class HttpDaemonEngineDriver implements MagnetStreamingEngineDriver {
  String baseUrl;
  final bool _customBaseUrl;
  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  MagnetDaemonFlavor? _detectedFlavor;

  HttpDaemonEngineDriver({
    this.baseUrl = 'http://127.0.0.1:3030',
  }) : _customBaseUrl = baseUrl != 'http://127.0.0.1:3030';

  Future<String> _resolveBaseUrl() async {
    if (!_customBaseUrl) {
      final cfg = await CodeEnvironmentConfig.load();
      baseUrl = cfg.effectiveMagnetEndpoint;
    }
    return baseUrl;
  }

  Future<MagnetDaemonFlavor> _ensureFlavor() async {
    return _detectedFlavor ??= await HttpDaemonProtocolAdapter.detectFlavor(_client, baseUrl);
  }

  @override
  String get id => 'http_daemon';

  @override
  String get name => '通用开源守护进程 (librqbit / Torrest)';

  @override
  String get description => '基于 Rust/Go/C++ 开源现代 BT 栈，全平台通用，纯白盒极速并发，支持顺序分片边下边播';

  @override
  bool get isSupported => true;

  @override
  Future<bool> isAvailable() async {
    final effective = await _resolveBaseUrl();
    return HttpDaemonProtocolAdapter.probeHealthy(_client, effective);
  }

  @override
  Future<bool> init() async {
    final effective = await _resolveBaseUrl();
    if (!await HttpDaemonProtocolAdapter.probeHealthy(_client, effective)) {
      _detectedFlavor = null;
      await MagnetLocalDaemonLauncher.instance.ensureRunning(
        healthProbe: (ep) => HttpDaemonProtocolAdapter.probeHealthy(_client, ep),
      );
    }
    final ok = await HttpDaemonProtocolAdapter.probeHealthy(_client, effective);
    if (ok) {
      _detectedFlavor = await HttpDaemonProtocolAdapter.detectFlavor(_client, effective);
    }
    return ok;
  }

  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    try {
      await _resolveBaseUrl();
      if (!await HttpDaemonProtocolAdapter.probeHealthy(_client, baseUrl)) {
        final started = await init();
        if (!started) return null;
      }
      final flavor = await _ensureFlavor();
      return await HttpDaemonProtocolAdapter.parseMagnet(_client, baseUrl, flavor, url);
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] parseMagnet error: $e');
      return null;
    }
  }

  @override
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex) async {
    try {
      await _resolveBaseUrl();
      final flavor = await _ensureFlavor();
      return await HttpDaemonProtocolAdapter.startStreaming(_client, baseUrl, flavor, torrentPathOrUrl, fileIndex);
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] startStreaming error: $e');
      return null;
    }
  }

  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId, {int? fileIndex}) async {
    try {
      await _resolveBaseUrl();
      final flavor = await _ensureFlavor();
      return await HttpDaemonProtocolAdapter.getTaskInfo(_client, baseUrl, flavor, taskId);
    } catch (_) {
      return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
    }
  }

  @override
  Future<bool> stopTask(String taskId) async {
    if (taskId.isEmpty || taskId == '-1') return true;
    try {
      await _resolveBaseUrl();
      final flavor = await _ensureFlavor();
      return await HttpDaemonProtocolAdapter.stopTask(_client, baseUrl, flavor, taskId);
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] stopTask error: $e');
      return true;
    }
  }

  @override
  Future<void> dispose() async {
    await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
    _client.close(force: true);
  }
}
