import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../market/market_service.dart';
import '../market/rule_import_service.dart';
import '../network/http_client.dart';
import '../toolkits/dsl_resource_pack_store.dart';
import '../toolkits/dsl_resource_pack_sync_service.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/magnet_tracker_store.dart';
import '../toolkits/runtime_env_installer_service.dart';
import '../toolkits/runtime_env_uninstaller.dart';
import '../toolkits/toolkit_models.dart';
import 'data_bootstrap_models.dart';

typedef BootstrapProgressCallback = void Function(
  BootstrapTaskStatus status,
  int receivedBytes,
  int totalBytes,
  String tempFilePath,
);

/// 五域初始化条目下载、断点续传、校验安装与精准卸载执行器
class DataBootstrapDomainExecutor {
  DataBootstrapDomainExecutor({
    Dio? dio,
    Directory? sandboxRootOverride,
    Future<BootstrapArtifact> Function(BootstrapCatalogItem item, String bootstrapRootUrl)?
        installOverride,
    Future<void> Function(BootstrapArtifact artifact)? uninstallOverride,
  })  : _dio = dio,
        _sandboxRootOverride = sandboxRootOverride,
        _installOverride = installOverride,
        _uninstallOverride = uninstallOverride;

  final Dio? _dio;
  final Directory? _sandboxRootOverride;
  final Future<BootstrapArtifact> Function(BootstrapCatalogItem item, String bootstrapRootUrl)?
      _installOverride;
  final Future<void> Function(BootstrapArtifact artifact)? _uninstallOverride;

  Dio get _http => _dio ?? AppHttpClient.instance.directDio;

  String get _sandboxRoot =>
      _sandboxRootOverride?.path ??
      EngineFileSystemBridge.persistentRootDirectory ??
      Directory.systemTemp.path;

  Future<BootstrapArtifact> installItem({
    required BootstrapItemCheckpoint checkpoint,
    required String bootstrapRootUrl,
    required CancelToken cancelToken,
    required BootstrapProgressCallback onProgress,
  }) async {
    final item = checkpoint.item;
    if (_installOverride != null) {
      onProgress(BootstrapTaskStatus.downloading, 0, item.sizeBytes, '');
      onProgress(BootstrapTaskStatus.installing, item.sizeBytes, item.sizeBytes, '');
      return _installOverride!(item, bootstrapRootUrl);
    }

    switch (item.domain) {
      case BootstrapDomain.runtimeEnv:
        return _installRuntimeEnv(
          checkpoint: checkpoint,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
      case BootstrapDomain.tvbox:
      case BootstrapDomain.catvod:
        onProgress(BootstrapTaskStatus.installing, 0, 1, '');
        return _installPackSubscription(item);
      case BootstrapDomain.hiker:
        onProgress(BootstrapTaskStatus.installing, 0, 1, '');
        return _installHikerCommand(item);
      case BootstrapDomain.python:
        return _installPythonSpider(
          checkpoint: checkpoint,
          bootstrapRootUrl: bootstrapRootUrl,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
    }
  }

  Future<BootstrapArtifact> _installRuntimeEnv({
    required BootstrapItemCheckpoint checkpoint,
    required CancelToken cancelToken,
    required BootstrapProgressCallback onProgress,
  }) async {
    final item = checkpoint.item;
    final kind = item.runtimeKind.trim().toLowerCase();
    final rtId = item.runtimeId.trim().isNotEmpty ? item.runtimeId.trim() : 'python';

    if (kind == 'pip_packages') {
      onProgress(BootstrapTaskStatus.installing, 0, 1, '');
      final res = await RuntimeEnvInstallerService.installPythonDeps(
        packages: item.packages.isNotEmpty ? item.packages : null,
        indexUrl: item.indexUrl,
      );
      if (res['ok'] != true) {
        throw StateError('${res['message'] ?? 'pip 依赖安装失败'}');
      }
      return BootstrapArtifact(
        domain: BootstrapDomain.runtimeEnv,
        runtimeId: rtId,
        runtimeKind: 'pip_packages',
      );
    }

    if (kind == 'trackers') {
      onProgress(BootstrapTaskStatus.downloading, 0, 1, '');
      final res = await RuntimeEnvInstallerService.updateTrackers(
        url: item.url,
        dio: _http,
        sandboxRootOverride: _sandboxRootOverride,
      );
      if (res['ok'] != true) {
        throw StateError('${res['message'] ?? 'Tracker 更新失败'}');
      }
      return const BootstrapArtifact(
        domain: BootstrapDomain.runtimeEnv,
        runtimeId: 'magnet',
        runtimeKind: 'trackers',
      );
    }

    if (kind == 'tvbox_manifest' ||
        (rtId == 'java' && item.url.toLowerCase().endsWith('.json'))) {
      onProgress(BootstrapTaskStatus.downloading, 0, 1, '');
      final urls = <String>[
        item.url,
        ...item.backupUrls,
      ].map((e) => e.trim()).where((u) => u.startsWith('http://') || u.startsWith('https://')).toList();
      if (urls.isEmpty) {
        throw StateError('Java / TVBox 运行时清单缺少有效下载地址: ${item.title}');
      }
      Map<String, dynamic>? lastRes;
      Object? lastErr;
      for (final manifestUrl in urls) {
        try {
          onProgress(BootstrapTaskStatus.installing, 0, 1, '');
          final res = await RuntimeEnvInstallerService.installTvboxManagedBundle(
            manifestUrl: manifestUrl,
            dio: _http,
            sandboxRootOverride: _sandboxRootOverride,
          );
          if (res['ok'] == true) {
            return BootstrapArtifact(
              domain: BootstrapDomain.runtimeEnv,
              runtimeId: 'java',
              runtimeKind: 'tvbox_manifest',
              filePath: '${res['installedPath'] ?? ''}',
            );
          }
          lastRes = res;
        } catch (e) {
          lastErr = e;
        }
      }
      throw StateError('${lastRes?['message'] ?? lastErr ?? 'TVBox 受管运行时安装失败'}');
    }

    if (!item.url.startsWith('http://') && !item.url.startsWith('https://')) {
      throw StateError('环境包缺少有效的 http/https 下载地址: ${item.title}');
    }
    final downloaded = await downloadResumable(
      url: item.url,
      extraUrls: item.backupUrls,
      targetFileName: '${item.id}_${_safeFileName(item.url, 'runtime.zip')}',
      existingPartPath: checkpoint.tempFilePath,
      expectedSha256: item.sha256,
      cancelToken: cancelToken,
      onProgress: (r, t, tempPath) =>
          onProgress(BootstrapTaskStatus.downloading, r, t, tempPath),
    );
    onProgress(BootstrapTaskStatus.installing, item.sizeBytes, item.sizeBytes, '');
    final res = await RuntimeEnvInstallerService.installFromFile(
      runtimeId: rtId,
      filePickerOverride: () async => downloaded.path,
      sandboxRootOverride: _sandboxRootOverride,
    );
    if (res['ok'] != true) {
      throw StateError('${res['message'] ?? '运行时解压安装失败'}');
    }
    return BootstrapArtifact(
      domain: BootstrapDomain.runtimeEnv,
      runtimeId: rtId,
      runtimeKind: 'binary',
      filePath: '${res['installedPath'] ?? ''}',
    );
  }

  Future<BootstrapArtifact> _installPackSubscription(BootstrapCatalogItem item) async {
    final kind = item.domain == BootstrapDomain.catvod ? 'catvod' : 'tvbox';
    final packId = 'bootstrap_${kind}_${_sanitizeId(item.id)}';
    final pack = DslResourcePack(
      id: packId,
      kind: kind,
      title: item.title,
      subscriptionUrl: item.url,
      backupUrls: item.backupUrls,
    );
    final res = await DslResourcePackSyncService.syncPack(pack, dio: _http);
    if (!res.ok) {
      throw StateError(res.message);
    }
    return BootstrapArtifact(
      domain: item.domain,
      packId: res.pack.id,
    );
  }

  Future<BootstrapArtifact> _installHikerCommand(BootstrapCatalogItem item) async {
    var rawCmd = item.command.trim();
    if (rawCmd.isEmpty && (item.url.startsWith('http://') || item.url.startsWith('https://'))) {
      final resp = await _http.get<String>(
        item.url,
        options: Options(responseType: ResponseType.plain),
      );
      rawCmd = (resp.data ?? '').trim();
    }
    if (rawCmd.isEmpty) {
      throw StateError('海阔短口令内容为空: ${item.title}');
    }
    final res = await RuleImportService.instance.parseAndImport(
      rawCmd,
      targetGroup: item.targetGroup.isNotEmpty ? item.targetGroup : null,
      activateImported: false,
    );
    if (!res.success || res.rules.isEmpty) {
      throw StateError(res.message);
    }
    final imported = res.rules.first;
    return BootstrapArtifact(
      domain: BootstrapDomain.hiker,
      ruleId: imported.id,
      ruleTitle: imported.title,
    );
  }

  Future<BootstrapArtifact> _installPythonSpider({
    required BootstrapItemCheckpoint checkpoint,
    required String bootstrapRootUrl,
    required CancelToken cancelToken,
    required BootstrapProgressCallback onProgress,
  }) async {
    final item = checkpoint.item;
    final downloadUrl = item.url.isNotEmpty
        ? item.url
        : (bootstrapRootUrl.isNotEmpty && item.scriptPath.isNotEmpty
            ? '${bootstrapRootUrl}python/${item.scriptPath.replaceFirst(RegExp(r'^/+'), '')}'
            : '');
    if (!downloadUrl.startsWith('http://') && !downloadUrl.startsWith('https://')) {
      throw StateError('Python 脚本缺少有效下载地址: ${item.title}');
    }

    final fileName = '${_sanitizeId(item.id)}.py';
    final downloaded = await downloadResumable(
      url: downloadUrl,
      targetFileName: fileName,
      existingPartPath: checkpoint.tempFilePath,
      expectedSha256: item.sha256,
      cancelToken: cancelToken,
      onProgress: (r, t, tempPath) =>
          onProgress(BootstrapTaskStatus.downloading, r, t, tempPath),
    );
    onProgress(BootstrapTaskStatus.installing, 1, 1, '');

    final destDir = Directory(p.join(_sandboxRoot, 'spiders', 'bootstrap'));
    if (!await destDir.exists()) await destDir.create(recursive: true);
    final destFile = File(p.join(destDir.path, fileName));
    if (await destFile.exists()) await destFile.delete();
    await downloaded.copy(destFile.path);
    await downloaded.delete();

    final sourceId = 'bootstrap_py_${_sanitizeId(item.id)}';
    final entry = ToolkitResourceEntry(
      id: sourceId,
      kind: 'tvbox_py',
      title: item.title,
      group: 'Python 初始化源',
      baseUrl: destFile.path,
      packId: 'bootstrap_python',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await DslResourceSourceStore.upsert(entry);

    return BootstrapArtifact(
      domain: BootstrapDomain.python,
      filePath: destFile.path,
      sourceId: sourceId,
      packId: 'bootstrap_python',
    );
  }

  /// 支持 HTTP Range `.part` 断点续传、GitHub/CDN 镜像回退与可选 SHA256 校验的通用下载器
  Future<File> downloadResumable({
    required String url,
    List<String> extraUrls = const [],
    required String targetFileName,
    String existingPartPath = '',
    String expectedSha256 = '',
    required CancelToken cancelToken,
    required void Function(int receivedBytes, int totalBytes, String tempPath) onProgress,
  }) async {
    final cacheDir = Directory(p.join(_sandboxRoot, 'bootstrap_downloads'));
    if (!await cacheDir.exists()) await cacheDir.create(recursive: true);

    final partFile = existingPartPath.trim().isNotEmpty
        ? File(existingPartPath.trim())
        : File(p.join(cacheDir.path, '$targetFileName.part'));
    if (!await partFile.parent.exists()) await partFile.parent.create(recursive: true);

    final candidates = <String>{
      for (final raw in [url, ...extraUrls])
        if (raw.trim().isNotEmpty) ...MarketService.buildMirrorUrls(raw.trim()),
    }.toList();
    Object? lastErr;
    StackTrace? lastSt;
    for (final candidate in candidates) {
      try {
        return await _downloadFromCandidate(
          url: candidate,
          partFile: partFile,
          cacheDir: cacheDir,
          targetFileName: targetFileName,
          expectedSha256: expectedSha256,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
      } on DioException catch (e, st) {
        if (CancelToken.isCancel(e) || cancelToken.isCancelled) rethrow;
        lastErr = e;
        lastSt = st;
      } catch (e, st) {
        if (cancelToken.isCancelled) rethrow;
        lastErr = e;
        lastSt = st;
      }
    }
    Error.throwWithStackTrace(lastErr ?? StateError('下载失败: $url'), lastSt ?? StackTrace.current);
  }

  Future<File> _downloadFromCandidate({
    required String url,
    required File partFile,
    required Directory cacheDir,
    required String targetFileName,
    required String expectedSha256,
    required CancelToken cancelToken,
    required void Function(int receivedBytes, int totalBytes, String tempPath) onProgress,
  }) async {
    final existingLen = await partFile.exists() ? await partFile.length() : 0;
    final resp = await _http.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: existingLen > 0 ? {'Range': 'bytes=$existingLen-'} : null,
        validateStatus: (s) => s != null && (s == 200 || s == 206 || s == 416),
      ),
    );

    final status = resp.statusCode ?? 200;
    final appendMode = status == 206 && existingLen > 0;
    var received = appendMode ? existingLen : 0;
    final headerLen = int.tryParse(resp.headers.value('content-length') ?? '0') ?? 0;
    final total = headerLen > 0 ? (appendMode ? existingLen + headerLen : headerLen) : 0;

    if (status != 416) {
      final sink = partFile.openWrite(mode: appendMode ? FileMode.append : FileMode.write);
      try {
        await for (final chunk in resp.data!.stream) {
          if (cancelToken.isCancelled) break;
          sink.add(chunk);
          received += chunk.length;
          onProgress(received, total, partFile.path);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
    }

    if (cancelToken.isCancelled) {
      throw DioException.requestCancelled(requestOptions: RequestOptions(path: url), reason: 'paused');
    }

    if (expectedSha256.trim().isNotEmpty) {
      final digest = await sha256.bind(partFile.openRead()).first;
      if (digest.toString().toLowerCase() != expectedSha256.trim().toLowerCase()) {
        await partFile.delete();
        throw StateError('文件 SHA256 校验失败，已清理损坏缓存');
      }
    }

    final finalFile = File(p.join(cacheDir.path, targetFileName));
    if (await finalFile.exists()) await finalFile.delete();
    return partFile.rename(finalFile.path);
  }

  Future<void> uninstallArtifact(BootstrapArtifact artifact) async {
    if (_uninstallOverride != null) {
      await _uninstallOverride!(artifact);
      return;
    }
    switch (artifact.domain) {
      case BootstrapDomain.tvbox:
      case BootstrapDomain.catvod:
        if (artifact.packId.isNotEmpty) {
          await DslResourcePackSyncService.deletePack(artifact.packId);
        }
        break;
      case BootstrapDomain.hiker:
        if (artifact.ruleId.isNotEmpty) {
          await AppDatabase.instance.deleteRule(artifact.ruleId);
          RuleImportService.changeNotifier.notifyRuleChanged();
        }
        break;
      case BootstrapDomain.python:
        if (artifact.sourceId.isNotEmpty) {
          await DslResourceSourceStore.remove(artifact.sourceId);
        }
        if (artifact.filePath.isNotEmpty) {
          final f = File(artifact.filePath);
          final allowedParent = p.join(_sandboxRoot, 'spiders', 'bootstrap');
          if (RuntimeEnvUninstaller.isPathInsideDir(f.path, allowedParent) && await f.exists()) {
            await f.delete();
          }
        }
        break;
      case BootstrapDomain.runtimeEnv:
        if (artifact.runtimeKind == 'trackers') {
          await MagnetTrackerStore.saveTrackers(
            rawText: '',
            sandboxRootOverride: _sandboxRootOverride,
          );
        } else if ((artifact.runtimeKind == 'binary' || artifact.runtimeKind == 'tvbox_manifest') &&
            artifact.runtimeId.isNotEmpty) {
          await RuntimeEnvUninstaller.uninstall(
            runtimeId: artifact.runtimeId,
            sandboxRootOverride: _sandboxRootOverride,
          );
        }
        break;
    }
  }

  static String _sanitizeId(String raw) => raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');

  static String _safeFileName(String url, String fallback) {
    final seg = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '';
    return seg.trim().isNotEmpty ? seg.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_') : fallback;
  }
}
