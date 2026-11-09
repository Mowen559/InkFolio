import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../database/app_database.dart';
import '../player/m3u8_quality_service.dart';

/// 离线下载任务状态
enum DownloadStatus {
  pending,
  downloading,
  paused,
  completed,
  failed,
}

/// 工业级 M3U8 离线分片下载与脱机自治缓存中枢
class DownloadService extends ChangeNotifier {
  static final DownloadService instance = DownloadService._internal();
  factory DownloadService() => instance;
  DownloadService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
      },
    ),
  );

  final Map<String, CancelToken> _activeTokens = {};
  final Map<String, double> _liveProgress = {};
  final Map<String, String> _liveStatus = {};

  String? _storageBaseDir;

  /// 初始化持久化存储根目录
  Future<void> init() async {
    if (_storageBaseDir != null) return;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      _storageBaseDir = p.join(docDir.path, 'deepcloud_downloads');
    } catch (_) {
      // 桌面或测试环境兜底
      _storageBaseDir = p.join(Directory.current.path, 'deepcloud_downloads');
    }
    final dir = Directory(_storageBaseDir!);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
  }

  /// 获取实时进度 (内存优先)
  double getProgress(String id, double fallback) {
    return _liveProgress[id] ?? fallback;
  }

  /// 获取实时状态 (内存优先)
  String getStatus(String id, String fallback) {
    return _liveStatus[id] ?? fallback;
  }

  /// 提交并加入下载任务
  Future<void> enqueueTask({
    required String id,
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
  }) async {
    await init();

    final existing = await AppDatabase.instance.getDownloadById(id);
    if (existing != null && existing['status'] == 'completed') {
      return;
    }

    final task = {
      'id': id,
      'rule_title': ruleTitle,
      'series_title': seriesTitle,
      'episode_title': episodeTitle,
      'video_url': videoUrl,
      'local_path': '',
      'progress': 0.0,
      'status': 'pending',
      'create_time': DateTime.now().millisecondsSinceEpoch,
    };

    await AppDatabase.instance.insertDownload(task);
    _liveStatus[id] = 'pending';
    _liveProgress[id] = 0.0;
    notifyListeners();

    // 触发执行
    startTask(id);
  }

  /// 启动或恢复下载
  Future<void> startTask(String id) async {
    await init();
    if (_activeTokens.containsKey(id)) return;

    final task = await AppDatabase.instance.getDownloadById(id);
    if (task == null) return;

    final cancelToken = CancelToken();
    _activeTokens[id] = cancelToken;
    _liveStatus[id] = 'downloading';
    notifyListeners();

    await AppDatabase.instance.updateDownloadStatus(id, 'downloading');

    // 异步执行下载，不阻塞调用方
    unawaited(_executeDownload(task, cancelToken));
  }

  /// 暂停任务
  Future<void> pauseTask(String id) async {
    final token = _activeTokens.remove(id);
    if (token != null && !token.isCancelled) {
      token.cancel('user_paused');
    }
    _liveStatus[id] = 'paused';
    notifyListeners();
    await AppDatabase.instance.updateDownloadStatus(id, 'paused');
  }

  /// 取消并彻底删除下载任务及本地文件
  Future<void> deleteTask(String id) async {
    await pauseTask(id);
    await init();

    // 删除本地分片目录
    final taskDir = Directory(p.join(_storageBaseDir!, id));
    if (await taskDir.exists()) {
      try {
        await taskDir.delete(recursive: true);
      } catch (e) {
        debugPrint('[DownloadService] 删除本地缓存目录异常: $e');
      }
    }

    _liveProgress.remove(id);
    _liveStatus.remove(id);
    await AppDatabase.instance.deleteDownload(id);
    notifyListeners();
  }

  /// 核心分片下载管道
  Future<void> _executeDownload(
    Map<String, dynamic> task,
    CancelToken cancelToken,
  ) async {
    final id = task['id'] as String;
    final originalUrl = task['video_url'] as String;
    final taskDir = Directory(p.join(_storageBaseDir!, id));

    if (!await taskDir.exists()) {
      await taskDir.create(recursive: true);
    }

    try {
      // 1. 码率感知与 Master Playlist 解析 (对齐 6.3 蓝光画质优先规范)
      String targetStreamUrl = originalUrl;
      try {
        final qualities =
            await M3u8QualityService.detectAndParseQualities(originalUrl);
        if (qualities.isNotEmpty) {
          targetStreamUrl = qualities.first.url;
        }
      } catch (_) {}

      // 2. 拉取播放列表文本
      final playlistResponse = await _dio.get<String>(
        targetStreamUrl,
        cancelToken: cancelToken,
      );
      final m3u8Content = playlistResponse.data ?? '';

      if (!m3u8Content.contains('#EXTINF')) {
        // 非合规 M3U8，可能为直链 MP4
        if (targetStreamUrl.toLowerCase().contains('.mp4')) {
          await _downloadDirectFile(
            id,
            targetStreamUrl,
            p.join(taskDir.path, 'video.mp4'),
            cancelToken,
          );
          return;
        }
        throw Exception('无法识别的流媒体索引格式');
      }

      // 3. 解析 TS 切片与 Key 密钥列表
      final lines = const LineSplitter().convert(m3u8Content);
      final List<String> segmentUrls = [];
      final List<String> rewrittenLines = [];
      int segmentIndex = 0;
      final uriBase = Uri.parse(targetStreamUrl);

      for (var line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;

        if (trimmed.startsWith('#')) {
          if (trimmed.startsWith('#EXT-X-KEY:')) {
            // 解析加密密钥 URI
            final keyMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
            if (keyMatch != null) {
              final rawKeyUri = keyMatch.group(1)!;
              final resolvedKeyUri = uriBase.resolve(rawKeyUri).toString();
              final localKeyName = 'enc.key';
              final localKeyFile = File(p.join(taskDir.path, localKeyName));

              if (!await localKeyFile.exists()) {
                await _dio.download(
                  resolvedKeyUri,
                  localKeyFile.path,
                  cancelToken: cancelToken,
                );
              }
              // 替换为本地密钥文件相对路径
              rewrittenLines.add(
                trimmed.replaceFirst(
                  rawKeyUri,
                  localKeyName,
                ),
              );
              continue;
            }
          }
          rewrittenLines.add(trimmed);
        } else {
          // TS 切片 URL
          final resolvedSegmentUrl = uriBase.resolve(trimmed).toString();
          segmentUrls.add(resolvedSegmentUrl);

          final localSegmentName = 'segment_${segmentIndex.toString().padLeft(5, '0')}.ts';
          rewrittenLines.add(localSegmentName);
          segmentIndex++;
        }
      }

      if (segmentUrls.isEmpty) {
        throw Exception('未探测到有效的音视频切片');
      }

      // 4. 并发拉取分片 (限制 3 并发，平稳下载并防止被封禁)
      final totalSegments = segmentUrls.length;
      int completedSegments = 0;

      // 检查已完成分片数量 (断点续传支持)
      for (int i = 0; i < totalSegments; i++) {
        final segFileName = 'segment_${i.toString().padLeft(5, '0')}.ts';
        final segFile = File(p.join(taskDir.path, segFileName));
        if (await segFile.exists() && await segFile.length() > 0) {
          completedSegments++;
        }
      }

      _liveProgress[id] = completedSegments / totalSegments;
      notifyListeners();

      // 建立任务队列
      final queue = List.generate(totalSegments, (index) => index);
      const concurrency = 3;
      final List<Future> workers = [];

      Future<void> worker() async {
        while (queue.isNotEmpty) {
          if (cancelToken.isCancelled) return;
          final i = queue.removeAt(0);
          final segFileName = 'segment_${i.toString().padLeft(5, '0')}.ts';
          final segFilePath = p.join(taskDir.path, segFileName);
          final segFile = File(segFilePath);

          if (await segFile.exists() && await segFile.length() > 0) {
            continue;
          }

          final segUrl = segmentUrls[i];
          final tempFilePath = '$segFilePath.tmp';

          try {
            await _dio.download(
              segUrl,
              tempFilePath,
              cancelToken: cancelToken,
              options: Options(
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
              ),
            );

            final tempFile = File(tempFilePath);
            if (await tempFile.exists()) {
              await tempFile.rename(segFilePath);
            }

            completedSegments++;
            final currentProgress = completedSegments / totalSegments;
            _liveProgress[id] = currentProgress;

            // 每完成 5 个切片或最后一篇，刷新状态
            if (completedSegments % 5 == 0 || completedSegments == totalSegments) {
              notifyListeners();
              await AppDatabase.instance.updateDownloadProgress(
                id,
                currentProgress,
                'downloading',
              );
            }
          } catch (e) {
            if (cancelToken.isCancelled) return;
            // 失败重试一次
            try {
              await _dio.download(
                segUrl,
                segFilePath,
                cancelToken: cancelToken,
              );
              completedSegments++;
            } catch (_) {
              debugPrint('[DownloadService] 切片 $i 下载失败: $segUrl');
            }
          }
        }
      }

      for (int c = 0; c < concurrency; c++) {
        workers.add(worker());
      }
      await Future.wait(workers);

      if (cancelToken.isCancelled) return;

      // 5. 生成本地脱网播放专用 index.m3u8 描述文件
      final localM3u8File = File(p.join(taskDir.path, 'index.m3u8'));
      await localM3u8File.writeAsString(
        rewrittenLines.join('\n'),
        flush: true,
      );

      // 6. 标记完成并入库
      _liveProgress[id] = 1.0;
      _liveStatus[id] = 'completed';
      _activeTokens.remove(id);
      notifyListeners();

      await AppDatabase.instance.updateDownloadProgress(
        id,
        1.0,
        'completed',
        localPath: localM3u8File.path,
      );
    } catch (e) {
      if (cancelToken.isCancelled) return;
      debugPrint('[DownloadService] 离线任务执行异常: $e');
      _liveStatus[id] = 'failed';
      _activeTokens.remove(id);
      notifyListeners();
      await AppDatabase.instance.updateDownloadStatus(id, 'failed');
    }
  }

  /// 针对 MP4 直链的单文件下载降级处理
  Future<void> _downloadDirectFile(
    String id,
    String url,
    String savePath,
    CancelToken cancelToken,
  ) async {
    try {
      await _dio.download(
        url,
        savePath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final progress = received / total;
            _liveProgress[id] = progress;
            notifyListeners();
          }
        },
      );

      _liveProgress[id] = 1.0;
      _liveStatus[id] = 'completed';
      _activeTokens.remove(id);
      notifyListeners();

      await AppDatabase.instance.updateDownloadProgress(
        id,
        1.0,
        'completed',
        localPath: savePath,
      );
    } catch (e) {
      if (cancelToken.isCancelled) return;
      _liveStatus[id] = 'failed';
      _activeTokens.remove(id);
      notifyListeners();
      await AppDatabase.instance.updateDownloadStatus(id, 'failed');
    }
  }
}
