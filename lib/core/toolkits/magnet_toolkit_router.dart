import '../player/magnet/magnet_manager.dart';
import '../player/magnet/magnet_models.dart';

/// 中立磁力引擎 DSL 工具包路由 (`toolkit: "magnet"`)
class MagnetToolkitRouter {
  MagnetToolkitRouter._();

  static Future<dynamic> query(String action, Map<String, dynamic> step) async {
    switch (action) {
      case 'listFiles':
        return _listFiles(step);
      case 'resolveFilePlay':
        return _resolveFilePlay(step);
      case 'resolveShare':
        return _resolveShare(step);
      case 'getTaskInfo':
        final tid = '${step['taskId'] ?? ''}'.trim();
        final info = await MagnetStreamingManager.instance.getTaskInfo(taskId: tid.isEmpty ? null : tid);
        return {
          'status': info.status,
          'downloadSpeed': info.downloadSpeed,
          'downloadSize': info.downloadSize,
          'fileSize': info.fileSize,
        };
      case 'stopTask':
        final tid = '${step['taskId'] ?? ''}'.trim();
        final ok = await MagnetStreamingManager.instance.stopTask(tid.isEmpty ? null : tid);
        return {'ok': ok};
      case 'listDrivers':
        final activeId = MagnetStreamingManager.instance.activeDriverId ?? '';
        return {
          'activeDriverId': activeId,
          'drivers': MagnetStreamingManager.instance
              .getSupportedDrivers()
              .map((d) => {
                    'id': d.id,
                    'name': d.name,
                    'description': d.description,
                    'active': d.id == activeId,
                  })
              .toList(),
        };
      case 'switchDriver':
        final driverId = '${step['driverId'] ?? step['id'] ?? ''}'.trim();
        final ok = await MagnetStreamingManager.instance.switchDriver(driverId);
        return {'ok': ok, 'activeDriverId': MagnetStreamingManager.instance.activeDriverId ?? ''};
      default:
        return null;
    }
  }

  static Future<List<Map<String, dynamic>>> _listFiles(Map<String, dynamic> step) async {
    final directUrl = '${step['url'] ?? ''}'.trim();
    final rawUrl = directUrl.isNotEmpty ? directUrl : '${step['fallbackUrl'] ?? ''}'.trim();
    if (rawUrl.isEmpty) {
      return const [
        {'id': 'empty-url', 'title': '未传入磁力或种子链接', 'subtitle': '请在链接识别或源页面传入有效地址', 'badge': '提示', 'isVideo': false}
      ];
    }
    final res = await MagnetStreamingManager.instance.parseMagnet(rawUrl);
    if (res == null || res.files.isEmpty) {
      final drv = MagnetStreamingManager.instance.activeDriver;
      final online = drv != null && await drv.isAvailable();
      if (online) {
        return [
          {
            'id': 'parse-timeout',
            'title': '引擎已就绪，但暂未拉取到文件列表',
            'subtitle': '当前引擎「${drv.name}」在线；该磁力做种数较少或元数据较慢，请点「刷新解析」重试或更换资源',
            'badge': '超时重试',
            'isVideo': false,
            'url': rawUrl,
          }
        ];
      }
      return [
        {
          'id': 'engine-hint',
          'title': '未能解析出种子文件列表',
          'subtitle': '当前引擎：${drv?.name ?? "未配置"}；若为桌面端，请先在「运行环境检测」安装 Torrest 或 rqbit',
          'badge': '未就绪',
          'isVideo': false,
          'url': rawUrl,
        }
      ];
    }

    final sorted = List<TorrentFileItem>.from(res.files)
      ..sort((a, b) {
        if (a.isVideo != b.isVideo) return a.isVideo ? -1 : 1;
        return b.fileSize.compareTo(a.fileSize);
      });

    return sorted.map((f) {
      final pathHint = f.subPath.isNotEmpty && f.subPath != f.fileName ? ' · ${f.subPath}' : '';
      return {
        'id': '${res.torrentPath}:${f.fileIndex}',
        'fileIndex': f.fileIndex,
        'torrentPath': res.torrentPath,
        'name': f.fileName,
        'title': '${f.isDiscImage ? "📀" : (f.isVideo ? "🎬" : "📄")} ${f.fileName}',
        'subtitle': '${f.formattedSize}$pathHint',
        'badge': f.isDiscImage ? '原盘镜像' : (f.isVideo ? '视频' : '文件'),
        'size': f.fileSize,
        'formattedSize': f.formattedSize,
        'isVideo': f.isVideo,
        'isDiscImage': f.isDiscImage,
        'url': rawUrl,
      };
    }).toList();
  }

  static Future<Map<String, dynamic>> _resolveFilePlay(Map<String, dynamic> step) async {
    final torrentPath = '${step['torrentPath'] ?? step['url'] ?? ''}'.trim();
    final fileIndex = int.tryParse('${step['fileIndex'] ?? 0}') ?? 0;
    if (torrentPath.isEmpty) {
      return const {'url': '', 'error': '缺少 torrentPath 参数'};
    }
    final res = await MagnetStreamingManager.instance.startStreaming(torrentPath, fileIndex);
    if (res == null || res.streamUrl.trim().isEmpty) {
      return const {'url': '', 'error': '创建磁力边下边播流失败，请检查磁力引擎是否在线'};
    }
    return {
      'url': res.streamUrl.trim(),
      'taskId': res.taskId,
      'engineId': res.engineId,
      if (res.fileName != null && res.fileName!.isNotEmpty) 'fileName': res.fileName,
    };
  }

  static Future<Map<String, dynamic>> _resolveShare(Map<String, dynamic> step) async {
    final rawUrl = '${step['url'] ?? ''}'.trim();
    if (rawUrl.isEmpty) return const {'url': '', 'error': '磁力链接为空'};
    final meta = await MagnetStreamingManager.instance.parseMagnet(rawUrl);
    if (meta == null || meta.files.isEmpty) {
      return const {'url': '', 'error': '种子解析超时或磁力引擎未启动，请检查运行环境检测'};
    }
    final videos = meta.videoFiles;
    final picked = videos.isNotEmpty ? videos.first : meta.files.first;
    final stream = await MagnetStreamingManager.instance.startStreaming(meta.torrentPath, picked.fileIndex);
    if (stream == null || stream.streamUrl.trim().isEmpty) {
      return const {'url': '', 'error': '开启磁力本地流代理失败'};
    }
    return {
      'url': stream.streamUrl.trim(),
      'title': picked.fileName,
      'fileName': picked.fileName,
      'isDiscImage': picked.isDiscImage,
      'taskId': stream.taskId,
      'engineId': stream.engineId,
    };
  }
}
