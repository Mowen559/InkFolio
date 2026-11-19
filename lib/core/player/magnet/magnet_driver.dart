import 'package:flutter/foundation.dart';
import 'magnet_models.dart';

/// 磁力流媒体解析引擎统一抽象驱动契约 (MagnetStreamingEngineDriver)
///
/// 任何底层的 P2P/P2SP 下载引擎（包括迅雷 JNI、librqbit、anacrolix/torrent、Torrest 等）
/// 必须实现本接口，严禁上层业务直接依赖任何具体的私有实现类。
abstract class MagnetStreamingEngineDriver {
  /// 驱动全局唯一标识（如 'thunder', 'librqbit', 'torrest', 'custom_daemon'）
  String get id;

  /// 驱动展示名称（如 '迅雷加速引擎 (Android)'）
  String get name;

  /// 驱动特性描述
  String get description;

  /// 当前宿主操作系统/平台是否支持该驱动（如 Thunder 仅 Android 返回 true）
  bool get isSupported;

  /// 驱动运行时可用性探活（如检测本地守护进程端口是否已开机、原生动态库是否加载就绪）
  Future<bool> isAvailable();

  /// 初始化驱动运行环境
  Future<bool> init();

  /// 解析磁力链接或种子为结构化元数据与文件树
  Future<TorrentMetadataResult?> parseMagnet(String url);

  /// 启动指定文件索引的边下边播任务，返回本地 HTTP 播放流地址
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex);

  /// 查询实时下载速率与状态
  Future<MagnetTaskProgress> getTaskInfo(String taskId, {int? fileIndex});

  /// 停止下载任务并释放资源（满足幂等契约）
  Future<bool> stopTask(String taskId);

  /// 销毁驱动并释放所有关联句柄
  Future<void> dispose();
}
