/// 种子文件项模型
class TorrentFileItem {
  final int fileIndex;
  final String fileName;
  final int fileSize;
  final String subPath;

  const TorrentFileItem({
    required this.fileIndex,
    required this.fileName,
    required this.fileSize,
    required this.subPath,
  });

  factory TorrentFileItem.fromMap(Map<dynamic, dynamic> map) {
    return TorrentFileItem(
      fileIndex: (map['fileIndex'] as num?)?.toInt() ?? 0,
      fileName: (map['fileName'] ?? '').toString(),
      fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
      subPath: (map['subPath'] ?? '').toString(),
    );
  }

  /// 判定该文件是否为光盘原盘镜像（ISO）
  bool get isDiscImage {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.iso');
  }

  /// 判定该文件是否为常见多媒体视频文件（含蓝光/DVD ISO 原盘镜像）
  bool get isVideo {
    final lower = fileName.toLowerCase();
    return isDiscImage ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.flv') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.wmv') ||
        lower.endsWith('.rmvb') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.webm');
  }

  /// 格式化文件体积大小为友好阅读字符串
  String get formattedSize {
    if (fileSize <= 0) return '未知大小';
    const kb = 1024;
    const mb = kb * 1024;
    const gb = mb * 1024;

    if (fileSize >= gb) {
      return '${(fileSize / gb).toStringAsFixed(1)} GB';
    } else if (fileSize >= mb) {
      return '${(fileSize / mb).toStringAsFixed(1)} MB';
    } else {
      return '${(fileSize / kb).toStringAsFixed(1)} KB';
    }
  }
}

/// 磁力解析得到的种子元数据
class TorrentMetadataResult {
  final String torrentPath;
  final bool multiFile;
  final int fileCount;
  final List<TorrentFileItem> files;

  const TorrentMetadataResult({
    required this.torrentPath,
    required this.multiFile,
    required this.fileCount,
    required this.files,
  });

  factory TorrentMetadataResult.fromMap(Map<dynamic, dynamic> map) {
    final rawList = map['files'] as List<dynamic>? ?? [];
    final fileItems = rawList
        .map((e) => TorrentFileItem.fromMap(e as Map<dynamic, dynamic>))
        .toList();

    return TorrentMetadataResult(
      torrentPath: (map['torrentPath'] ?? '').toString(),
      multiFile: map['multiFile'] as bool? ?? false,
      fileCount: (map['fileCount'] as num?)?.toInt() ?? fileItems.length,
      files: fileItems,
    );
  }

  /// 过滤出所有视频文件，并按文件体积从大到小排序
  List<TorrentFileItem> get videoFiles {
    final list = files.where((f) => f.isVideo).toList();
    list.sort((a, b) => b.fileSize.compareTo(a.fileSize));
    return list;
  }
}

/// 边下边播启动结果与本地 HTTP 流地址信息
class MagnetStreamResult {
  final String taskId;
  final String streamUrl;
  final String? engineId;
  final String? fileName;

  const MagnetStreamResult({
    required this.taskId,
    required this.streamUrl,
    this.engineId,
    this.fileName,
  });

  factory MagnetStreamResult.fromMap(Map<dynamic, dynamic> map) {
    return MagnetStreamResult(
      taskId: (map['taskId'] ?? '').toString(),
      streamUrl: (map['streamUrl'] ?? '').toString(),
      engineId: map['engineId']?.toString(),
      fileName: map['fileName']?.toString(),
    );
  }
}

/// 磁力/种子下载任务实时状态与速率
class MagnetTaskProgress {
  final int status; // 0: 准备中/等待, 1: 下载中, 2: 成功, 3: 失败, 4: 暂停
  final int downloadSpeed; // 字节/秒
  final int downloadSize;
  final int fileSize;

  const MagnetTaskProgress({
    required this.status,
    required this.downloadSpeed,
    required this.downloadSize,
    required this.fileSize,
  });

  String get formattedSpeed {
    if (downloadSpeed <= 0) return '0 KB/s';
    if (downloadSpeed >= 1024 * 1024) {
      return '${(downloadSpeed / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    return '${(downloadSpeed / 1024).toStringAsFixed(0)} KB/s';
  }

  double get progressPercent {
    if (fileSize <= 0) return 0.0;
    return (downloadSize / fileSize).clamp(0.0, 1.0);
  }
}
