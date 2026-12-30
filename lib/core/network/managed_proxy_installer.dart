import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'http_client.dart';
import 'managed_proxy_profile_store.dart';
import 'managed_proxy_system_helper.dart';
import 'proxy_engine_adapter.dart';

/// 受管代理内核安装包下载、校验与本地导入纯逻辑执行器（保持 `ManagedProxyRuntimeService` 精简 ≤ 500 行）
class ManagedProxyInstaller {
  ManagedProxyInstaller._();

  static Future<({File binary, String sha256Hex, String? version})> importFromLocal({
    required File sourceFile,
    required Directory targetDir,
    String? expectedSha256,
  }) async {
    final res = await ManagedProxySystemHelper.installBinaryFromFile(
      sourceFile: sourceFile,
      targetDir: targetDir,
      expectedSha256: expectedSha256,
    );
    final version = await ManagedProxySystemHelper.probeBinaryVersion(res.binary);
    return (binary: res.binary, sha256Hex: res.sha256Hex, version: version);
  }

  static Future<String> resolveReleaseAssetUrl({
    required ProxyEngineAdapter adapter,
    Map<String, dynamic>? manifest,
  }) async {
    final api = '${manifest?['releaseApi'] ?? ''}'.trim();
    final endpoint = api.startsWith('https://') ? api : adapter.defaultReleaseApi;
    final resp = await AppHttpClient.instance.dio.get<dynamic>(
      endpoint,
      options: Options(
        headers: const {'Accept': 'application/vnd.github+json'},
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    return adapter.selectReleaseAssetUrl(data, manifest: manifest);
  }

  static Future<({File binary, String sha256Hex, String? version})> downloadAndInstall({
    required ProxyEngineAdapter adapter,
    required Directory targetDir,
    String? downloadUrl,
    String? expectedSha256,
    Map<String, dynamic>? manifest,
    void Function(String msg)? onLog,
    void Function(double progress)? onProgress,
  }) async {
    var targetUrl = (downloadUrl ?? '').trim();
    if (targetUrl.isEmpty) {
      targetUrl = await resolveReleaseAssetUrl(adapter: adapter, manifest: manifest);
    }
    final uri = Uri.tryParse(targetUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('无效的内核下载地址');
    }
    await targetDir.create(recursive: true);
    final fileName = p.basename(uri.path).isNotEmpty ? p.basename(uri.path) : '${adapter.engineId}.zip';
    final tmpFile = File(p.join(targetDir.path, 'download_${DateTime.now().millisecondsSinceEpoch}_$fileName'));
    onLog?.call('开始下载代理内核 (${adapter.engineId}): $targetUrl');
    int lastPct = -1;
    await AppHttpClient.instance.dio.download(
      targetUrl,
      tmpFile.path,
      options: Options(receiveTimeout: const Duration(seconds: 120)),
      onReceiveProgress: (received, total) {
        if (total <= 0) return;
        final pct = ((received / total) * 100).floor().clamp(0, 100);
        if (pct != lastPct && (pct == 100 || pct - lastPct >= 3)) {
          lastPct = pct;
          onProgress?.call(received / total);
        }
      },
    );
    try {
      return await importFromLocal(
        sourceFile: tmpFile,
        targetDir: targetDir,
        expectedSha256: expectedSha256,
      );
    } finally {
      if (await tmpFile.exists()) await tmpFile.delete().catchError((_) => tmpFile);
    }
  }

  /// 检测并自动恢复上次异常强杀残留的 Windows 系统代理快照
  static Future<bool> recoverStaleWindowsProxy(ManagedProxyProfileStore store) async {
    if (!Platform.isWindows) return false;
    final stale = await store.readSystemProxySnapshot();
    if (stale == null) return false;
    bool restored = false;
    final cur = await ManagedProxySystemHelper.captureWindowsSystemProxy();
    if (cur != null && cur.proxyEnable == 1 && stale.managedPort > 0 && cur.proxyServer.contains('127.0.0.1:${stale.managedPort}')) {
      await ManagedProxySystemHelper.applyWindowsSystemProxy(enable: false, restoreSnapshot: stale.snapshot);
      restored = true;
    }
    await store.clearSystemProxySnapshot();
    return restored;
  }

  static Future<({bool ok, SystemProxySnapshot? snapshot, bool enabled, String? error})> toggleWindowsSystemProxy({
    required bool enable,
    required int? mixedPort,
    required SystemProxySnapshot? currentSnapshot,
    required ManagedProxyProfileStore store,
  }) async {
    if (!Platform.isWindows) {
      return (ok: false, snapshot: currentSnapshot, enabled: false, error: '当前平台系统代理请使用应用内全局模式或系统网络偏好设置');
    }
    if (enable) {
      final snap = currentSnapshot ?? await ManagedProxySystemHelper.captureWindowsSystemProxy();
      if (snap != null && mixedPort != null) {
        await store.persistSystemProxySnapshot(snap, managedPort: mixedPort);
      }
      final ok = await ManagedProxySystemHelper.applyWindowsSystemProxy(enable: true, port: mixedPort);
      return (ok: ok, snapshot: snap, enabled: ok, error: ok ? null : '写入系统代理失败');
    }
    await ManagedProxySystemHelper.applyWindowsSystemProxy(enable: false, restoreSnapshot: currentSnapshot);
    await store.clearSystemProxySnapshot();
    return (ok: true, snapshot: null, enabled: false, error: null);
  }
}
