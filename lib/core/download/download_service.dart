import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../domain/models/rule.dart';
import '../config/download_preferences.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import '../player/local_download_live_handler.dart';
import '../player/local_media_proxy_service.dart';
import 'download_live_stream_state.dart';
import 'download_media_classifier.dart';
import 'download_novel_executor.dart';
import 'download_progress_dispatcher.dart';
import 'download_task_runner.dart';

export 'download_media_classifier.dart' show DownloadMediaType;

enum DownloadStatus { pending, downloading, paused, completed, failed }

/// 全品类离线下载与视频边下边播调度中枢
class DownloadService extends ChangeNotifier {
  static final DownloadService instance = DownloadService._internal();
  factory DownloadService() => instance;
  DownloadService._internal() {
    DownloadPreferences.instance.addListener(_pumpQueue);
  }

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      headers: {'User-Agent': AppHttpClient.platformDefaultUa},
    ),
  );

  final Map<String, CancelToken> _activeTokens = {};
  final ListQueue<String> _pendingQueue = ListQueue<String>();
  final Set<String> _pendingSet = <String>{};
  final Map<String, double> _liveProgress = {};
  final Map<String, String> _liveStatus = {};
  final Map<String, int> _liveBytes = {};
  final Map<String, LiveHlsSession> _liveHlsSessions = {};
  final Map<String, LiveDirectSession> _liveDirectSessions = {};

  int? _maxConcurrentTasksOverride;
  int get maxConcurrentTasks =>
      _maxConcurrentTasksOverride ?? DownloadPreferences.instance.maxConcurrentTasks;
  set maxConcurrentTasks(int value) {
    _maxConcurrentTasksOverride = value < 1 ? 1 : value;
    _pumpQueue();
  }

  @visibleForTesting
  void clearMaxConcurrentTasksOverride() => _maxConcurrentTasksOverride = null;

  late final DownloadProgressDispatcher _dispatcher = DownloadProgressDispatcher(
    onNotify: notifyListeners,
    onPersistDb: (id, progress, bytes) =>
        AppDatabase.instance.updateDownloadProgress(id, progress, 'downloading', totalBytes: bytes),
  );

  String? _storageBaseDir;
  bool _recoveredStale = false;

  String? get storageBaseDir => _storageBaseDir;
  int get taskListVersion => _dispatcher.taskListVersion;
  @visibleForTesting
  int get activeTaskCount => _activeTokens.length;
  @visibleForTesting
  int get pendingQueueCount => _pendingQueue.length;
  LiveHlsSession? getLiveHlsSession(String id) => _liveHlsSessions[id];
  LiveDirectSession? getLiveDirectSession(String id) => _liveDirectSessions[id];

  void _bumpStructureAndNotify() => _dispatcher.bumpStructureAndNotify();

  @visibleForTesting
  void registerLiveSessionsForTest({LiveHlsSession? hls, LiveDirectSession? direct}) {
    if (hls != null) _liveHlsSessions[hls.taskId] = hls;
    if (direct != null) _liveDirectSessions[direct.taskId] = direct;
  }

  /// 初始化持久化存储目录，并将上次异常退出遗留的 downloading 任务恢复为 paused
  Future<void> init() async {
    if (_storageBaseDir == null) {
      try {
        final docDir = await getApplicationDocumentsDirectory();
        _storageBaseDir = p.join(docDir.path, 'deepcloud_downloads');
      } catch (_) {
        _storageBaseDir = p.join(Directory.current.path, 'deepcloud_downloads');
      }
      final dir = Directory(_storageBaseDir!);
      if (!await dir.exists()) await dir.create(recursive: true);
    }
    if (!_recoveredStale) {
      _recoveredStale = true;
      try {
        await AppDatabase.instance.recoverStaleDownloadingTasks();
      } catch (_) {}
    }
  }

  double getProgress(String id, double fallback) => _liveProgress[id] ?? fallback;
  String getStatus(String id, String fallback) => _liveStatus[id] ?? fallback;
  int getDiskBytes(String id, int fallback) => _liveBytes[id] ?? fallback;

  /// 提交单资源离线下载（视频 / 音乐 / 听书 / 小说单本 / 图片），支持自定义 Headers 与 DSL 解包
  Future<void> enqueueTask({
    required String id,
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
    String? mediaType,
    String? ruleType,
    String? detailUrl,
    Map<String, String>? headers,
    String? metaJson,
  }) async {
    await init();
    final existing = await AppDatabase.instance.getDownloadById(id);
    if (existing != null && existing['status'] == 'completed') {
      final localPath = existing['local_path']?.toString() ?? '';
      if (localPath.isNotEmpty && File(localPath).existsSync()) return;
    }

    final unpacked = DownloadMediaClassifier.unpackUrlAndHeaders(
      videoUrl,
      extraHeaders: headers,
    );
    final inferred = DownloadMediaClassifier.infer(
      explicitType: mediaType,
      ruleType: ruleType,
      ruleTitle: ruleTitle,
      url: videoUrl,
    );

    final task = {
      'id': id,
      'rule_title': ruleTitle,
      'series_title': seriesTitle,
      'episode_title': episodeTitle,
      'video_url': videoUrl,
      'local_path': '',
      'media_type': inferred.key,
      'total_bytes': 0,
      'headers_json': jsonEncode(unpacked.headers),
      'error_message': '',
      'meta_json': metaJson ?? '',
      'progress': 0.0,
      'status': 'pending',
      'create_time': DateTime.now().millisecondsSinceEpoch,
    };

    await AppDatabase.instance.insertDownload(task);
    _liveStatus[id] = 'pending';
    _liveProgress[id] = 0.0;
    _liveBytes[id] = 0;
    _dispatcher.clearTask(id);
    _enqueuePending(id);
    _bumpStructureAndNotify();
    _pumpQueue();
  }

  /// 提交小说多章节离线打包任务
  Future<void> enqueueNovelChapters({
    required String id,
    required String ruleTitle,
    required String bookTitle,
    required String label,
    required List<Map<String, dynamic>> chapters,
    required HikerRule? rule,
    String? detailUrl,
    int startIndex = 0,
    int? maxCount,
  }) async {
    await init();
    final meta = jsonEncode({
      'kind': 'novel_chapters',
      'detailUrl': detailUrl ?? '',
      'ruleTitle': rule?.title ?? ruleTitle,
      'startIndex': startIndex,
      'maxCount': maxCount,
      'chapters': chapters,
    });
    await AppDatabase.instance.insertDownload({
      'id': id,
      'rule_title': ruleTitle,
      'series_title': bookTitle,
      'episode_title': label,
      'video_url': detailUrl ?? 'novel://$id',
      'local_path': '',
      'media_type': DownloadMediaType.novel.key,
      'total_bytes': 0,
      'headers_json': '{}',
      'error_message': '',
      'meta_json': meta,
      'progress': 0.0,
      'status': 'downloading',
      'create_time': DateTime.now().millisecondsSinceEpoch,
    });

    final cancelToken = CancelToken();
    _activeTokens[id] = cancelToken;
    _liveStatus[id] = 'downloading';
    _liveProgress[id] = 0.0;
    _bumpStructureAndNotify();

    final taskDir = Directory(p.join(_storageBaseDir!, id));
    if (!await taskDir.exists()) await taskDir.create(recursive: true);

    unawaited(() async {
      try {
        final result = await DownloadNovelExecutor.executeChapters(
          taskDir: taskDir,
          chapters: chapters,
          rule: rule,
          detailUrl: detailUrl,
          cancelToken: cancelToken,
          startIndex: startIndex,
          maxCount: maxCount,
          onProgress: (prog, bytes) => _reportProgress(id, prog, bytes),
        );
        if (!cancelToken.isCancelled) {
          await _markCompleted(id, result.localPath, result.totalBytes);
        }
      } catch (e) {
        await _handleTaskError(id, cancelToken, e);
      }
    }());
  }

  /// 提交漫画/图集多图离线打包任务
  Future<void> enqueueImageAlbum({
    required String id, required String ruleTitle, required String albumTitle,
    required String chapterTitle, required List<String> imageUrls, Map<String, String>? headers,
  }) async {
    await enqueueTask(
      id: id, ruleTitle: ruleTitle, seriesTitle: albumTitle, episodeTitle: chapterTitle,
      videoUrl: imageUrls.isNotEmpty ? imageUrls.first : '', mediaType: DownloadMediaType.image.key,
      headers: headers, metaJson: jsonEncode({'kind': 'image_album', 'images': imageUrls}),
    );
  }

  void _enqueuePending(String id, {bool front = false}) {
    if (_activeTokens.containsKey(id)) return;
    if (_pendingSet.contains(id)) {
      if (!front) return;
      _pendingQueue.remove(id);
    } else {
      _pendingSet.add(id);
    }
    front ? _pendingQueue.addFirst(id) : _pendingQueue.addLast(id);
  }

  void _pumpQueue() {
    final cap = maxConcurrentTasks < 1 ? 1 : maxConcurrentTasks;
    while (_activeTokens.length < cap && _pendingQueue.isNotEmpty) {
      final nextId = _pendingQueue.removeFirst();
      _pendingSet.remove(nextId);
      if (_activeTokens.containsKey(nextId)) continue;
      final token = CancelToken();
      _activeTokens[nextId] = token;
      unawaited(_runQueuedTask(nextId, token));
    }
  }

  Future<void> _runQueuedTask(String id, CancelToken cancelToken) async {
    try {
      await init();
      if (cancelToken.isCancelled) return;
      final task = await AppDatabase.instance.getDownloadById(id);
      if (task == null || cancelToken.isCancelled) return;
      _liveStatus[id] = 'downloading';
      _bumpStructureAndNotify();
      await AppDatabase.instance.updateDownloadStatus(id, 'downloading', errorMessage: '');
      if (cancelToken.isCancelled) return;
      await _executeTask(task, cancelToken);
    } catch (e) {
      await _handleTaskError(id, cancelToken, e);
    } finally {
      if (identical(_activeTokens[id], cancelToken)) {
        _activeTokens.remove(id);
      }
      _pumpQueue();
    }
  }

  Future<void> startTask(String id, {bool prioritize = false}) async {
    await init();
    if (_activeTokens.containsKey(id)) return;
    final cap = maxConcurrentTasks < 1 ? 1 : maxConcurrentTasks;
    if (!prioritize && _activeTokens.length >= cap) {
      _enqueuePending(id, front: true);
      _liveStatus[id] = 'pending';
      _bumpStructureAndNotify();
      await AppDatabase.instance.updateDownloadStatus(id, 'pending', errorMessage: '');
      return;
    }
    _pendingSet.remove(id);
    _pendingQueue.remove(id);
    final cancelToken = CancelToken();
    _activeTokens[id] = cancelToken;
    unawaited(_runQueuedTask(id, cancelToken));
  }

  Future<void> pauseTask(String id) async {
    _pendingSet.remove(id);
    _pendingQueue.remove(id);
    final token = _activeTokens.remove(id);
    if (token != null && !token.isCancelled) token.cancel('user_paused');
    _liveDirectSessions[id]?.isStopped = true;
    _liveStatus[id] = 'paused';
    _dispatcher.clearTask(id);
    _bumpStructureAndNotify();
    final prog = _liveProgress[id];
    final bytes = _liveBytes[id];
    if (prog != null || bytes != null) {
      await AppDatabase.instance.updateDownloadProgress(id, prog ?? 0.0, 'paused', totalBytes: bytes ?? 0);
    } else {
      await AppDatabase.instance.updateDownloadStatus(id, 'paused');
    }
    _pumpQueue();
  }

  Future<void> deleteTask(String id) async {
    await pauseTask(id);
    await init();
    _liveHlsSessions.remove(id);
    _liveDirectSessions.remove(id);
    LocalDownloadLiveHandler.evictOfflineDirCache(id);
    final taskDir = Directory(p.join(_storageBaseDir!, id));
    if (await taskDir.exists()) {
      try { await taskDir.delete(recursive: true); } catch (e) { debugPrint('[DownloadService] 删除目录失败: $e'); }
    }
    _liveProgress.remove(id);
    _liveStatus.remove(id);
    _liveBytes.remove(id);
    await AppDatabase.instance.deleteDownload(id);
    _bumpStructureAndNotify();
  }

  Future<int> deleteTasksByMediaType(DownloadMediaType type, {String? status}) async {
    await init();
    final all = await AppDatabase.instance.getAllDownloads();
    int count = 0;
    for (final row in all) {
      final rowType = DownloadMediaClassifier.infer(
        explicitType: row['media_type']?.toString(),
        url: row['video_url']?.toString() ?? '',
      );
      final rowStatus = getStatus(row['id'] as String, row['status']?.toString() ?? '');
      if (rowType == type && (status == null || rowStatus == status)) {
        await deleteTask(row['id'] as String);
        count++;
      }
    }
    return count;
  }

  /// 为播放器生成「边下边播」本地代理播放地址（若尚未启动任务，确保拉起并等待活流就绪）
  Future<String?> prepareStreamablePlayUrl(String id) async {
    await init();
    final task = await AppDatabase.instance.getDownloadById(id);
    if (task == null) return null;
    final localPath = task['local_path']?.toString() ?? '';
    if (task['status'] == 'completed' && localPath.isNotEmpty && File(localPath).existsSync()) {
      return 'file://$localPath';
    }
    if (!_activeTokens.containsKey(id)) await startTask(id, prioritize: true);

    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      if (_liveHlsSessions.containsKey(id)) {
        final port = await LocalMediaProxyService.instance.start();
        return 'http://127.0.0.1:$port/download-live/${Uri.encodeComponent(id)}/index.m3u8';
      }
      final direct = _liveDirectSessions[id];
      if (direct != null && (direct.flushedBytes > 0 || direct.isCompleted)) {
        final port = await LocalMediaProxyService.instance.start();
        return 'http://127.0.0.1:$port/download-live/${Uri.encodeComponent(id)}/media';
      }
      if (_liveStatus[id] == 'failed' && !_activeTokens.containsKey(id)) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    return getStreamableUrlIfReady(id);
  }

  /// 查询已就绪的内存实时流地址（非阻塞）
  Future<String?> getStreamableUrlIfReady(String id) async {
    if (_liveHlsSessions.containsKey(id)) {
      final port = await LocalMediaProxyService.instance.start();
      return 'http://127.0.0.1:$port/download-live/${Uri.encodeComponent(id)}/index.m3u8';
    }
    if (_liveDirectSessions.containsKey(id)) {
      final port = await LocalMediaProxyService.instance.start();
      return 'http://127.0.0.1:$port/download-live/${Uri.encodeComponent(id)}/media';
    }
    return null;
  }

  /// 供本地边下边播代理优先拉取当前及紧邻切片，确保拖动进度零浪费复用流量
  Future<File?> ensureHlsSegmentForPlayback(String id, int segmentIndex) async {
    final session = _liveHlsSessions[id];
    if (session == null) return null;
    final existing = session.segmentFile(segmentIndex);
    if (await existing.exists() && await existing.length() > 0) return existing;
    session.prioritizeWindow(segmentIndex, lookAhead: 3);
    return session.fetchSegmentNow(segmentIndex);
  }

  /// 查找匹配的已完成或下载中离线任务（供播放器与音频引擎优先命中）
  Future<Map<String, dynamic>?> findMatchingTask({
    String? seriesTitle,
    String? episodeTitle,
    String? url,
  }) async {
    if (!AppDatabase.isInitialized) return null;
    final all = await AppDatabase.instance.getAllDownloads();
    for (final row in all) {
      final sameSeries = seriesTitle != null &&
          seriesTitle.isNotEmpty &&
          row['series_title'] == seriesTitle &&
          (episodeTitle == null || episodeTitle.isEmpty || row['episode_title'] == episodeTitle);
      final sameUrl = url != null && url.isNotEmpty && row['video_url'] == url;
      if (sameSeries || sameUrl) return row;
    }
    return null;
  }

  /// 按媒体类型统计当前离线下载库大小与数量
  Future<Map<DownloadMediaType, ({int count, int bytes})>> getStorageStatsByType() async {
    await init();
    return DownloadTaskRunner.measureStorageStatsByType(
      baseDir: _storageBaseDir!,
      resolveBytes: getDiskBytes,
    );
  }

  Future<void> _executeTask(Map<String, dynamic> task, CancelToken cancelToken) {
    final id = task['id'] as String;
    return DownloadTaskRunner.runTask(
      task: task, taskDir: Directory(p.join(_storageBaseDir!, id)), dio: _dio, cancelToken: cancelToken,
      onHlsSession: (s) => _liveHlsSessions[id] = s, onDirectSession: (s) => _liveDirectSessions[id] = s,
      onProgress: (prog, bytes) => _reportProgress(id, prog, bytes),
      onCompleted: (path, bytes) => _markCompleted(id, path, bytes),
      onFailed: (err) => _handleTaskError(id, cancelToken, err),
    );
  }

  Future<void> _reportProgress(String id, double progress, int bytes) async {
    _liveProgress[id] = progress;
    _liveBytes[id] = bytes;
    _dispatcher.recordProgress(id, progress, bytes);
  }

  Future<void> _markCompleted(String id, String localPath, int totalBytes) async {
    _liveProgress[id] = 1.0;
    _liveStatus[id] = 'completed';
    _liveBytes[id] = totalBytes;
    _dispatcher.clearTask(id);
    _activeTokens.remove(id);
    await AppDatabase.instance.updateDownloadProgress(
      id, 1.0, 'completed',
      localPath: localPath, totalBytes: totalBytes, errorMessage: '',
    );
    _bumpStructureAndNotify();
    _pumpQueue();
  }

  Future<void> _handleTaskError(String id, CancelToken token, Object error) async {
    if (token.isCancelled) return;
    _dispatcher.clearTask(id);
    _activeTokens.remove(id);
    _liveDirectSessions[id]?.isStopped = true;
    _liveStatus[id] = 'failed';
    final msg = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
    await AppDatabase.instance.updateDownloadStatus(id, 'failed', errorMessage: msg);
    _bumpStructureAndNotify();
    _pumpQueue();
  }
}
