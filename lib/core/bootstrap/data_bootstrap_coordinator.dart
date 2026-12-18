import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'data_bootstrap_checkpoint_store.dart';
import 'data_bootstrap_domain_executor.dart';
import 'data_bootstrap_manifest_client.dart';
import 'data_bootstrap_models.dart';

/// 五域初始化数据后台调度与断点续传协调器（环境依赖优先、有界并发、重启自动续传、精准卸载）
class DataBootstrapCoordinator extends ChangeNotifier {
  static final DataBootstrapCoordinator instance = DataBootstrapCoordinator();

  DataBootstrapCoordinator({
    BootstrapCheckpointStore? checkpointStore,
    DataBootstrapDomainExecutor? executor,
    int maxConcurrent = 2,
  })  : _store = checkpointStore ?? BootstrapCheckpointStore(),
        _executor = executor ?? DataBootstrapDomainExecutor(),
        _maxConcurrent = maxConcurrent;

  final BootstrapCheckpointStore _store;
  final DataBootstrapDomainExecutor _executor;
  final int _maxConcurrent;

  BootstrapSessionState _state = const BootstrapSessionState();
  bool _loaded = false;
  bool _isRunning = false;
  CancelToken? _batchCancelToken;

  BootstrapSessionState get state => _state;
  bool get isRunning => _isRunning;
  bool get hasResumableSession => _state.hasResumableWork;
  bool get hasCompletedArtifacts => _state.hasCompletedWork;

  BootstrapItemCheckpoint? checkpointFor(String itemId) => _state.checkpoints[itemId];

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final loaded = await _store.load();
    var normalized = false;
    final nextMap = <String, BootstrapItemCheckpoint>{};
    for (final entry in loaded.checkpoints.entries) {
      final cp = entry.value;
      if (cp.status == BootstrapTaskStatus.downloading ||
          cp.status == BootstrapTaskStatus.installing) {
        nextMap[entry.key] = cp.copyWith(status: BootstrapTaskStatus.paused);
        normalized = true;
      } else {
        nextMap[entry.key] = cp;
      }
    }
    _state = BootstrapSessionState(
      repoBaseUrl: loaded.repoBaseUrl,
      checkpoints: nextMap,
      updatedAtMs: loaded.updatedAtMs,
    );
    if (normalized) await _store.save(_state);
    notifyListeners();
  }

  /// 开启或更新批量初始化任务（已完成的项跳过，环境依赖自动排在最前执行）
  Future<void> startBatch(
    List<BootstrapCatalogItem> selected, {
    required String repoUrl,
  }) async {
    await _enqueueItems(selected, repoUrl: repoUrl);
    unawaited(_drainQueue());
  }

  /// 执行单个向导步骤选中的条目，并在本步全部条目执行结束时返回是否全部成功
  Future<bool> runStepItems(
    List<BootstrapCatalogItem> selected, {
    required String repoUrl,
  }) async {
    await _enqueueItems(selected, repoUrl: repoUrl);
    await _drainQueue();
    return selected.every(
      (it) => _state.checkpoints[it.id]?.status == BootstrapTaskStatus.completed,
    );
  }

  Future<void> _enqueueItems(
    List<BootstrapCatalogItem> selected, {
    required String repoUrl,
  }) async {
    await ensureLoaded();
    if (selected.isEmpty) return;

    final nextMap = Map<String, BootstrapItemCheckpoint>.from(_state.checkpoints);
    for (final item in selected) {
      final existing = nextMap[item.id];
      if (existing != null && existing.status == BootstrapTaskStatus.completed) {
        continue;
      }
      nextMap[item.id] = (existing ?? BootstrapItemCheckpoint(item: item)).copyWith(
        item: item,
        status: BootstrapTaskStatus.pending,
        errorMessage: '',
      );
    }
    _state = BootstrapSessionState(
      repoBaseUrl: repoUrl,
      checkpoints: nextMap,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _store.save(_state);
    notifyListeners();
  }

  Future<void> resumePending() async {
    await ensureLoaded();
    if (_isRunning) return;
    final nextMap = <String, BootstrapItemCheckpoint>{};
    var changed = false;
    for (final entry in _state.checkpoints.entries) {
      final cp = entry.value;
      if (cp.status == BootstrapTaskStatus.paused || cp.status == BootstrapTaskStatus.failed) {
        nextMap[entry.key] = cp.copyWith(status: BootstrapTaskStatus.pending, errorMessage: '');
        changed = true;
      } else {
        nextMap[entry.key] = cp;
      }
    }
    if (changed) {
      _state = BootstrapSessionState(
        repoBaseUrl: _state.repoBaseUrl,
        checkpoints: nextMap,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _store.save(_state);
      notifyListeners();
    }
    await _drainQueue();
  }

  Future<void> pauseAll() async {
    _batchCancelToken?.cancel('paused_by_user');
    final nextMap = <String, BootstrapItemCheckpoint>{};
    for (final entry in _state.checkpoints.entries) {
      final cp = entry.value;
      nextMap[entry.key] = cp.status.isResumable && cp.status != BootstrapTaskStatus.failed
          ? cp.copyWith(status: BootstrapTaskStatus.paused)
          : cp;
    }
    _state = BootstrapSessionState(
      repoBaseUrl: _state.repoBaseUrl,
      checkpoints: nextMap,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _isRunning = false;
    await _store.save(_state);
    notifyListeners();
  }

  Future<void> _drainQueue() async {
    if (_isRunning) return;
    _isRunning = true;
    final token = CancelToken();
    _batchCancelToken = token;
    notifyListeners();

    final bootstrapRoot = DataBootstrapManifestClient.deriveBootstrapRootUrl(_state.repoBaseUrl);
    try {
      // 第 1 阶段：优先串行执行所有 runtime_env 依赖配置（确保后续脚本与规则有环境可用）
      final envPending = _pendingItemsFor(onlyRuntimeEnv: true);
      for (final cp in envPending) {
        if (token.isCancelled) break;
        await _runSingle(cp.itemId, bootstrapRoot, token);
      }

      // 第 2 阶段：有界并发执行其余四个板块（TVBox / CatVod / 海阔 / Python）
      while (!token.isCancelled) {
        final queue = _pendingItemsFor(onlyRuntimeEnv: false);
        if (queue.isEmpty) break;
        final batch = queue.take(_maxConcurrent).toList();
        await Future.wait([
          for (final cp in batch) _runSingle(cp.itemId, bootstrapRoot, token),
        ]);
      }
    } finally {
      if (identical(_batchCancelToken, token)) {
        _batchCancelToken = null;
      }
      _isRunning = false;
      await _store.save(_state);
      notifyListeners();
    }
  }

  List<BootstrapItemCheckpoint> _pendingItemsFor({required bool onlyRuntimeEnv}) {
    final list = _state.checkpoints.values
        .where((cp) =>
            cp.status == BootstrapTaskStatus.pending &&
            (onlyRuntimeEnv
                ? cp.domain == BootstrapDomain.runtimeEnv
                : cp.domain != BootstrapDomain.runtimeEnv))
        .toList();
    list.sort((a, b) {
      final domCmp = a.domain.priorityOrder.compareTo(b.domain.priorityOrder);
      if (domCmp != 0) return domCmp;
      if (onlyRuntimeEnv) {
        final aIsPip = a.item.runtimeKind == 'pip_packages' ? 1 : 0;
        final bIsPip = b.item.runtimeKind == 'pip_packages' ? 1 : 0;
        return aIsPip.compareTo(bIsPip);
      }
      return 0;
    });
    return list;
  }

  Future<void> _runSingle(String itemId, String bootstrapRoot, CancelToken token) async {
    final current = _state.checkpoints[itemId];
    if (current == null || token.isCancelled) return;

    var lastSavedMs = 0;
    void updateCp(BootstrapItemCheckpoint next, {bool persist = false}) {
      final map = Map<String, BootstrapItemCheckpoint>.from(_state.checkpoints);
      map[itemId] = next;
      _state = BootstrapSessionState(
        repoBaseUrl: _state.repoBaseUrl,
        checkpoints: map,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      notifyListeners();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (persist || now - lastSavedMs >= 500) {
        lastSavedMs = now;
        unawaited(_store.save(_state));
      }
    }

    try {
      final artifact = await _executor.installItem(
        checkpoint: current,
        bootstrapRootUrl: bootstrapRoot,
        cancelToken: token,
        onProgress: (status, received, total, tempPath) {
          final prev = _state.checkpoints[itemId] ?? current;
          updateCp(
            prev.copyWith(
              status: status,
              progressBytes: received,
              totalBytes: total > 0 ? total : prev.totalBytes,
              tempFilePath: tempPath.isNotEmpty ? tempPath : prev.tempFilePath,
            ),
            persist: status != prev.status,
          );
        },
      );
      final latest = _state.checkpoints[itemId] ?? current;
      updateCp(
        latest.copyWith(
          status: BootstrapTaskStatus.completed,
          tempFilePath: '',
          errorMessage: '',
          artifact: artifact,
        ),
        persist: true,
      );
    } on DioException catch (e) {
      final latest = _state.checkpoints[itemId] ?? current;
      final isCancelled = CancelToken.isCancel(e) || token.isCancelled;
      updateCp(
        latest.copyWith(
          status: isCancelled ? BootstrapTaskStatus.paused : BootstrapTaskStatus.failed,
          retryCount: isCancelled ? latest.retryCount : latest.retryCount + 1,
          errorMessage: isCancelled ? '' : '${e.message ?? e}',
        ),
        persist: true,
      );
    } catch (e) {
      final latest = _state.checkpoints[itemId] ?? current;
      updateCp(
        latest.copyWith(
          status: token.isCancelled ? BootstrapTaskStatus.paused : BootstrapTaskStatus.failed,
          retryCount: latest.retryCount + 1,
          errorMessage: '$e'.replaceFirst('Bad state: ', ''),
        ),
        persist: true,
      );
    }
  }

  Future<void> uninstallItem(String itemId) async {
    await ensureLoaded();
    final cp = _state.checkpoints[itemId];
    if (cp == null) return;
    if (cp.artifact != null) {
      await _executor.uninstallArtifact(cp.artifact!);
    }
    await _cleanupPartFile(cp.tempFilePath);
    final nextMap = Map<String, BootstrapItemCheckpoint>.from(_state.checkpoints)..remove(itemId);
    _state = BootstrapSessionState(
      repoBaseUrl: _state.repoBaseUrl,
      checkpoints: nextMap,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _store.save(_state);
    notifyListeners();
  }

  Future<void> uninstallDomain(BootstrapDomain domain) async {
    await ensureLoaded();
    final targets = _state.checkpoints.values
        .where((c) => c.domain == domain)
        .map((c) => c.itemId)
        .toList();
    for (final id in targets) {
      await uninstallItem(id);
    }
  }

  Future<void> uninstallAll() async {
    await pauseAll();
    final allIds = _state.checkpoints.keys.toList();
    for (final id in allIds) {
      await uninstallItem(id);
    }
  }

  Future<void> _cleanupPartFile(String path) async {
    if (path.trim().isEmpty) return;
    try {
      final f = File(path.trim());
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
