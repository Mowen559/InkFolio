import 'package:flutter/foundation.dart';
import 'magnet/magnet_models.dart';
import 'magnet/magnet_driver.dart';
import 'magnet/magnet_manager.dart';

export 'magnet/magnet_models.dart';
export 'magnet/magnet_driver.dart';
export 'magnet/magnet_manager.dart';

/// 向前兼容别名，确保存量代码与测试无缝运行
typedef ThunderStreamResult = MagnetStreamResult;
typedef ThunderTaskProgress = MagnetTaskProgress;

/// 迅雷与通用磁力边下边播兼容服务 (ThunderService)
///
/// 内部全面委托给 [MagnetStreamingManager]，面向通用驱动接口。
class ThunderService {
  ThunderService._();
  static final ThunderService instance = ThunderService._();

  int get activeTaskId => int.tryParse(MagnetStreamingManager.instance.currentTaskId ?? '-1') ?? -1;

  /// 检测当前平台是否支持原生迅雷 P2SP 引擎 (目前仅 Android 可用)
  static bool get isSupported {
    final driver = MagnetStreamingManager.instance.registeredDrivers
        .where((d) => d.id == 'thunder')
        .firstOrNull;
    return driver?.isSupported ?? false;
  }

  /// 判定 URL 是否属于磁力链或迅雷专用直链
  static bool isMagnetOrThunder(String? url) {
    return MagnetStreamingManager.isMagnetOrThunder(url);
  }

  /// 初始化原生迅雷引擎
  Future<bool> init() async {
    final driver = MagnetStreamingManager.instance.registeredDrivers
        .where((d) => d.id == 'thunder')
        .firstOrNull;
    if (driver == null) return false;
    return await driver.init();
  }

  /// 解析磁力链接为种子元数据
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    return await MagnetStreamingManager.instance.parseMagnet(url);
  }

  /// 启动指定视频索引文件的边下边播任务，返回本地 HTTP 播放流地址
  Future<MagnetStreamResult?> startStreaming(String torrentPath, int fileIndex) async {
    return await MagnetStreamingManager.instance.startStreaming(torrentPath, fileIndex);
  }

  /// 查询实时下载速率与状态
  Future<MagnetTaskProgress> getTaskInfo({int? taskId, int? fileIndex}) async {
    return await MagnetStreamingManager.instance.getTaskInfo(
      taskId: taskId?.toString(),
      fileIndex: fileIndex,
    );
  }

  /// 停止下载任务
  Future<bool> stopTask([int? taskId]) async {
    return await MagnetStreamingManager.instance.stopTask(taskId?.toString());
  }
}
