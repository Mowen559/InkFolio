import 'dart:async';
import 'dart:collection';
import 'dart:io';

/// 进行中的 HLS (M3U8) 边下边播实时状态会话
class LiveHlsSession {
  final String taskId;
  final Directory taskDir;
  final Map<String, String> headers;
  final List<String> segmentUrls;
  final List<String> templateLines;
  final String? encKeyPath;
  final String? initMapPath;
  final bool forcePng2Ts;

  final ListQueue<int> _priorityQueue = ListQueue<int>();
  final Set<int> _pendingSet;
  final Map<int, Future<File?>> inFlightSegments = {};
  final Future<File?> Function(int index) fetchSegmentNow;
  bool isCompleted = false;

  LiveHlsSession({
    required this.taskId,
    required this.taskDir,
    required this.headers,
    required this.segmentUrls,
    required this.templateLines,
    required this.encKeyPath,
    required this.initMapPath,
    required this.forcePng2Ts,
    required this.fetchSegmentNow,
  }) : _pendingSet = Set<int>.from(List.generate(segmentUrls.length, (i) => i));

  /// 预标记启动扫描阶段已落盘的切片索引，避免工作协程重复触发文件 stat
  void markAlreadyDownloaded(Iterable<int> completedIndices) {
    for (final idx in completedIndices) {
      _pendingSet.remove(idx);
    }
  }

  bool isSegmentPending(int index) => _pendingSet.contains(index);

  File segmentFile(int index) {
    final name = 'segment_${index.toString().padLeft(5, '0')}.ts';
    return File('${taskDir.path}${Platform.pathSeparator}$name');
  }

  /// 将播放器即将读取的分片提前到高优调度队列头部（附带后续 2 片预读）
  void prioritizeWindow(int centerIndex, {int lookAhead = 2}) {
    for (int offset = lookAhead; offset >= 0; offset--) {
      final idx = centerIndex + offset;
      if (idx >= 0 && idx < segmentUrls.length && _pendingSet.contains(idx)) {
        _priorityQueue.addFirst(idx);
      }
    }
  }

  /// 工作协程领取下一个待下载分片索引
  int? popNextSegmentIndex() {
    while (_priorityQueue.isNotEmpty) {
      final candidate = _priorityQueue.removeFirst();
      if (_pendingSet.remove(candidate)) return candidate;
    }
    if (_pendingSet.isEmpty) return null;
    final next = _pendingSet.first;
    _pendingSet.remove(next);
    return next;
  }

  /// 按播放代理需求构造实时 M3U8 清单，重写 Key/Map/TS 指向本地代理端口
  String buildProxyPlaylist(String baseProxyUrlPrefix) {
    final out = StringBuffer();
    int segIdx = 0;
    for (final line in templateLines) {
      if (line == '__ENC_KEY_PLACEHOLDER__') {
        out.writeln('#EXT-X-KEY:METHOD=AES-128,URI="$baseProxyUrlPrefix/key"');
      } else if (line.startsWith('__ENC_KEY_LINE__:')) {
        final rawLine = line.substring('__ENC_KEY_LINE__:'.length);
        out.writeln(
          rawLine.replaceFirst(
            RegExp(r'URI="[^"]+"'),
            'URI="$baseProxyUrlPrefix/key"',
          ),
        );
      } else if (line == '__EXT_X_MAP_PLACEHOLDER__') {
        out.writeln('#EXT-X-MAP:URI="$baseProxyUrlPrefix/map"');
      } else if (line == '__SEGMENT_PLACEHOLDER__') {
        out.writeln('$baseProxyUrlPrefix/seg/$segIdx');
        segIdx++;
      } else {
        out.writeln(line);
      }
    }
    return out.toString();
  }
}

/// 进行中的直链文件（如 MP4）渐进式边下边播实时状态会话
class LiveDirectSession {
  final String taskId;
  final String partFilePath;
  final String finalFilePath;
  final String sourceUrl;
  final Map<String, String> headers;
  final String mimeType;
  int flushedBytes;
  int totalBytes;
  bool isCompleted;
  bool isStopped;
  bool hasActiveViewer;

  LiveDirectSession({
    required this.taskId,
    required this.partFilePath,
    required this.finalFilePath,
    required this.sourceUrl,
    required this.headers,
    this.mimeType = 'video/mp4',
    this.flushedBytes = 0,
    this.totalBytes = 0,
    this.isCompleted = false,
    this.isStopped = false,
    this.hasActiveViewer = false,
  });

  File get activeFile {
    final finalFile = File(finalFilePath);
    if (isCompleted && finalFile.existsSync()) return finalFile;
    final partFile = File(partFilePath);
    if (partFile.existsSync()) return partFile;
    return finalFile;
  }
}
