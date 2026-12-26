import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'e2ee_sync_key_service.dart';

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

  /// 轻量节流、单槽合并与静默退避状态（默认 60s 心跳，最小可配至 15s）
  static const int defaultHeartbeatSeconds = 60;
  static const int minDeltaSeconds = 10;
  static const List<int> _backoffSeconds = [60, 120, 300];
  int _lastSentAtMs = 0;
  int _lastSentPosSeconds = -1;
  String _lastSentVideoUrl = '';
  int _consecutiveFailures = 0;
  bool _inFlight = false;
  HandoffPointer? _pendingSlot;

  HandoffPointer? get activePointer => _activePointer;
  bool get isChecking => _isChecking;
  int get consecutiveFailures => _consecutiveFailures;

  String _pointerSignature(HandoffPointer p) => '${p.videoUrl}_${p.updatedAt}';

  /// 清除已忽略指针记录与节流/退避状态 (供测试或重置状态使用)
  void clearDismissedSignatures() {
    _dismissedSignatures.clear();
  }

  void resetThrottleForTesting() {
    _lastSentAtMs = 0;
    _lastSentPosSeconds = -1;
    _lastSentVideoUrl = '';
    _consecutiveFailures = 0;
    _inFlight = false;
    _pendingSlot = null;
  }

  /// 上报当前设备播放活动指针至云端（默认 60s + 变化≥10s 才发送；force=true 用于暂停/切集/退后台）
  Future<void> reportPlaybackPointer({
    required String seriesTitle,
    required String episodeTitle,
    required String ruleTitle,
    required int positionSeconds,
    required int durationSeconds,
    required String videoUrl,
    String? detailUrl,
    bool force = false,
    int heartbeatSeconds = defaultHeartbeatSeconds,
    int? nowMsOverride,
    bool? loggedInOverride,
    bool? e2eeEnabledOverride,
    Future<void> Function(Map<String, dynamic> payload)? uploaderOverride,
    Future<void> Function(String key, String value)? localSaveOverride,
  }) async {
    // 过滤小于 5 秒的初始加载
    if (positionSeconds < 5) return;

    final nowMs = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final minIntervalSec = heartbeatSeconds < 15 ? 15 : heartbeatSeconds;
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
      updatedAt: nowMs,
    );

    // 1. 本地轻量快照兜底（不阻塞播放）
    final saveLocal = localSaveOverride ?? AppDatabase.instance.putVar;
    try {
      await saveLocal('last_active_playback_pointer', jsonEncode(pointer.toJson()));
    } catch (_) {}

    final auth = CloudAuthService.instance;
    final isLoggedIn = loggedInOverride ?? (auth.isLoggedIn && auth.token != null);
    if (!isLoggedIn) return;
    // 与「隐私与历史云端加密同步」开关对齐：关闭时绝不向云端 Redis 明文上报片名/videoUrl
    final uid = (auth.userId ?? '').trim();
    final cloudAllowed = e2eeEnabledOverride ?? (uid.isNotEmpty && await E2eeSyncKeyService.instance.isEnabled(uid));
    if (!cloudAllowed) return;

    final sameVideo = videoUrl == _lastSentVideoUrl;
    final deltaPos = (positionSeconds - _lastSentPosSeconds).abs();
    final backoffMs = _consecutiveFailures > 0
        ? _backoffSeconds[(_consecutiveFailures - 1).clamp(0, _backoffSeconds.length - 1)] * 1000
        : 0;
    final requiredGapMs = max(minIntervalSec * 1000, backoffMs);

    if (!force && sameVideo && _lastSentAtMs > 0) {
      if (nowMs - _lastSentAtMs < requiredGapMs) return;
      if (deltaPos < minDeltaSeconds) return;
    } else if (!force && _consecutiveFailures > 0 && nowMs - _lastSentAtMs < backoffMs) {
      return;
    }

    // 2. 单槽覆盖：在途请求未返回时只保留最新一条，绝不排队堆积
    if (_inFlight) {
      _pendingSlot = pointer;
      return;
    }

    await _flushSlot(pointer, uploaderOverride: uploaderOverride);
  }

  Future<void> _flushSlot(
    HandoffPointer initial, {
    Future<void> Function(Map<String, dynamic> payload)? uploaderOverride,
  }) async {
    _inFlight = true;
    HandoffPointer? current = initial;
    final auth = CloudAuthService.instance;
    try {
      while (current != null) {
        _pendingSlot = null;
        final payload = current.toJson();
        _lastSentAtMs = current.updatedAt;
        try {
          if (uploaderOverride != null) {
            await uploaderOverride(payload);
          } else {
            await auth.executeAuthorizedRequest(
              'POST',
              '/api/v1/media/sync/handoff',
              data: payload,
              client: _dio,
            );
          }
          _lastSentPosSeconds = current.positionSeconds;
          _lastSentVideoUrl = current.videoUrl;
          _consecutiveFailures = 0;
        } catch (e) {
          _consecutiveFailures++;
          // 静默容错，不阻断播放器、不弹窗；若失败时仍有更新槽位，留待下次心跳/恢复补传（不丢本地快照）
          if (_consecutiveFailures <= 3) {
            debugPrint('[CloudHandoffService] 跨端接力上报静默退避(#$_consecutiveFailures): $e');
          }
          _pendingSlot = null;
          break;
        }
        current = _pendingSlot;
      }
    } finally {
      _inFlight = false;
    }
  }

  /// 检查是否存在可接力的跨端活动指针
  Future<HandoffPointer?> checkLatestHandoff() async {
    final auth = CloudAuthService.instance;
    _isChecking = true;

    try {
      final uid = (auth.userId ?? '').trim();
      final cloudAllowed = auth.isLoggedIn && auth.token != null && uid.isNotEmpty &&
          await E2eeSyncKeyService.instance.isEnabled(uid);
      if (cloudAllowed) {
        const path = '/api/v1/media/sync/handoff';
        final response = await auth.executeAuthorizedRequest('GET', path, client: _dio);

        if (response != null &&
            (response.statusCode ?? 0) >= 200 &&
            (response.statusCode ?? 0) < 300 &&
            response.data is Map &&
            response.data['data'] != null) {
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
