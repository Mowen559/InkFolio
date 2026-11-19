import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../magnet_driver.dart';
import '../magnet_models.dart';

/// 迅雷 P2SP 边下边播原生驱动 (ThunderEngineDriver)
///
/// 依赖 Android 平台的 libxl_thunder_sdk.so / libxl_stat.so 及 Java 协议栈。
class ThunderEngineDriver implements MagnetStreamingEngineDriver {
  static const MethodChannel _channel = MethodChannel('deepcloud/thunder');
  bool _initialized = false;

  @override
  String get id => 'thunder';

  @override
  String get name => '迅雷 P2SP 加速引擎 (Android 原生)';

  @override
  String get description => '海阔视界原装迅雷 JNI 内核，具备独家 P2SP 历史节点加速与死种恢复能力';

  @override
  bool get isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  @override
  Future<bool> isAvailable() async {
    if (!isSupported) return false;
    if (_initialized) return true;
    return await init();
  }

  @override
  Future<bool> init() async {
    if (!isSupported) return false;
    try {
      final res = await _channel.invokeMethod<bool>('initEngine');
      _initialized = res ?? false;
      return _initialized;
    } catch (e) {
      debugPrint('[ThunderEngineDriver] init error: $e');
      return false;
    }
  }

  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    if (!isSupported) return null;
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>('parseMagnet', {'url': url});
      if (map != null) {
        return TorrentMetadataResult.fromMap(map);
      }
    } catch (e) {
      debugPrint('[ThunderEngineDriver] parseMagnet error: $e');
    }
    return null;
  }

  @override
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex) async {
    if (!isSupported) return null;
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>('startStreaming', {
        'torrentPath': torrentPathOrUrl,
        'fileIndex': fileIndex,
      });
      if (map != null) {
        return MagnetStreamResult(
          taskId: (map['taskId'] ?? '').toString(),
          streamUrl: (map['streamUrl'] ?? '').toString(),
          engineId: id,
        );
      }
    } catch (e) {
      debugPrint('[ThunderEngineDriver] startStreaming error: $e');
    }
    return null;
  }

  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId, {int? fileIndex}) async {
    if (!isSupported) {
      return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
    }
    try {
      final tidInt = int.tryParse(taskId) ?? -1;
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>('getTaskInfo', {
        'taskId': tidInt,
        if (fileIndex != null) 'fileIndex': fileIndex,
      });
      if (map != null) {
        return MagnetTaskProgress(
          status: (map['status'] as num?)?.toInt() ?? 0,
          downloadSpeed: (map['downloadSpeed'] as num?)?.toInt() ?? 0,
          downloadSize: (map['downloadSize'] as num?)?.toInt() ?? 0,
          fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (_) {}
    return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
  }

  @override
  Future<bool> stopTask(String taskId) async {
    final tidInt = int.tryParse(taskId) ?? -1;
    if (tidInt <= 0) return true;
    if (!isSupported) return true;
    try {
      final res = await _channel.invokeMethod<bool>('stopTask', {'taskId': tidInt});
      return res ?? true;
    } catch (e) {
      debugPrint('[ThunderEngineDriver] stopTask error: $e');
      return true;
    }
  }

  @override
  Future<void> dispose() async {
    _initialized = false;
  }
}
