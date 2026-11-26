import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';

/// 跨端设备播放接力活动指针实体 (高价值微数据，单条仅 ~300 字节)
class HandoffPointer {
  final String deviceName;
  final String seriesTitle;
  final String episodeTitle;
  final String ruleTitle;
  final int positionSeconds;
  final int durationSeconds;
  final String videoUrl;
  final String? detailUrl;
  final int updatedAt;

  const HandoffPointer({
    required this.deviceName,
    required this.seriesTitle,
    required this.episodeTitle,
    required this.ruleTitle,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.videoUrl,
    this.detailUrl,
    required this.updatedAt,
  });

  factory HandoffPointer.fromJson(Map<String, dynamic> json) {
    return HandoffPointer(
      deviceName: json['deviceName']?.toString() ?? '其它设备',
      seriesTitle: json['seriesTitle']?.toString() ?? '',
      episodeTitle: json['episodeTitle']?.toString() ?? '',
      ruleTitle: json['ruleTitle']?.toString() ?? '',
      positionSeconds: (json['positionSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      videoUrl: json['videoUrl']?.toString() ?? '',
      detailUrl: json['detailUrl']?.toString(),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'deviceName': deviceName,
      'seriesTitle': seriesTitle,
      'episodeTitle': episodeTitle,
      'ruleTitle': ruleTitle,
      'positionSeconds': positionSeconds,
      'durationSeconds': durationSeconds,
      'videoUrl': videoUrl,
      'detailUrl': detailUrl,
      'updatedAt': updatedAt,
    };
  }

  /// 格式化进度时间 (如 14:20 / 45:00)
  String get progressFormatted {
    final posM = (positionSeconds ~/ 60).toString().padLeft(2, '0');
    final posS = (positionSeconds % 60).toString().padLeft(2, '0');
    if (durationSeconds > 0) {
      final durM = (durationSeconds ~/ 60).toString().padLeft(2, '0');
      final durS = (durationSeconds % 60).toString().padLeft(2, '0');
      return '$posM:$posS / $durM:$durS';
    }
    return '$posM:$posS';
  }
}

/// 跨设备高价值接力续播中枢 (CloudHandoffService)
/// 将珍贵的云端带宽与算力集中于跨端毫秒级接力，大体积历史与切片自动卸载至私有 WebDAV
class CloudHandoffService extends ChangeNotifier {
  static final CloudHandoffService instance = CloudHandoffService._internal();
  factory CloudHandoffService() => instance;
  CloudHandoffService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
    ),
  );

  HandoffPointer? _activePointer;
  bool _isChecking = false;
  final Set<String> _dismissedSignatures = {};

  HandoffPointer? get activePointer => _activePointer;
  bool get isChecking => _isChecking;

  String _pointerSignature(HandoffPointer p) => '${p.videoUrl}_${p.updatedAt}';

  /// 清除已忽略指针记录 (供测试或重置状态使用)
  void clearDismissedSignatures() {
    _dismissedSignatures.clear();
  }

  /// 上报当前设备播放活动指针至云端
  Future<void> reportPlaybackPointer({
    required String seriesTitle,
    required String episodeTitle,
    required String ruleTitle,
    required int positionSeconds,
    required int durationSeconds,
    required String videoUrl,
    String? detailUrl,
  }) async {
    // 过滤小于 5 秒的初始加载
    if (positionSeconds < 5) return;

    final auth = CloudAuthService.instance;
    final pointer = HandoffPointer(
      deviceName: defaultTargetPlatform == TargetPlatform.android
          ? 'Android 设备'
          : '桌面端',
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      videoUrl: videoUrl,
      detailUrl: detailUrl,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

    // 1. 本地轻量快照兜底
    await AppDatabase.instance.putVar(
      'last_active_playback_pointer',
      jsonEncode(pointer.toJson()),
    );

    // 2. 如果已登录云端账号，提交至云端极简中继接口 (刀刃上的微数据)
    if (auth.isLoggedIn && auth.token != null) {
      try {
        const path = '/api/v1/media/sync/handoff';
        final headers = await auth.buildAuthorizedHeaders('POST', path);
        await _dio.post(
          '${auth.serverBaseUrl}$path',
          data: pointer.toJson(),
          options: Options(headers: headers),
        );
      } catch (e) {
        // 静默容错，不阻断播放器
        debugPrint('[CloudHandoffService] 跨端接力指针上报旁路降级: $e');
      }
    }
  }

  /// 检查是否存在可接力的跨端活动指针
  Future<HandoffPointer?> checkLatestHandoff() async {
    final auth = CloudAuthService.instance;
    _isChecking = true;

    try {
      if (auth.isLoggedIn && auth.token != null) {
        const path = '/api/v1/media/sync/handoff';
        final headers = await auth.buildAuthorizedHeaders('GET', path);
        final response = await _dio.get(
          '${auth.serverBaseUrl}$path',
          options: Options(headers: headers),
        );

        if (response.data is Map && response.data['data'] != null) {
          final data = response.data['data'] as Map<String, dynamic>;
          final pointer = HandoffPointer.fromJson(data);
          // 仅在 48 小时内的有效接力有效
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - pointer.updatedAt < 48 * 3600 * 1000) {
            // 已忽略或已消费的同一播放指针不再重复弹出
            if (_dismissedSignatures.contains(_pointerSignature(pointer))) {
              _isChecking = false;
              return null;
            }
            _activePointer = pointer;
            notifyListeners();
            _isChecking = false;
            return pointer;
          }
        }
      }
    } catch (_) {
      // 网络离线时静默回退
    }

    // 回退到本地快照
    final localJson =
        await AppDatabase.instance.getVar('last_active_playback_pointer');
    if (localJson != null && localJson.isNotEmpty) {
      try {
        final pointer =
            HandoffPointer.fromJson(jsonDecode(localJson) as Map<String, dynamic>);
        if (!_dismissedSignatures.contains(_pointerSignature(pointer))) {
          _activePointer = pointer;
          notifyListeners();
          _isChecking = false;
          return pointer;
        }
      } catch (_) {}
    }

    _isChecking = false;
    _activePointer = null;
    notifyListeners();
    return null;
  }

  /// 忽略或关闭当前接力条 (记录签名，杜绝同会话重复骚扰)
  void dismissPointer() {
    if (_activePointer != null) {
      _dismissedSignatures.add(_pointerSignature(_activePointer!));
    }
    _activePointer = null;
    notifyListeners();
  }
}
