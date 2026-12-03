import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 桌面小组件单条快照数据模型
class WidgetSnapshotEntry {
  final String id;
  final String title;
  final String subtitle;
  final String deepLink;
  final int updatedAtMs;

  const WidgetSnapshotEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.deepLink,
    required this.updatedAtMs,
  });

  static String _clip(String raw, int maxLen) {
    final trimmed = raw.trim();
    return trimmed.length <= maxLen ? trimmed : trimmed.substring(0, maxLen);
  }

  Map<String, dynamic> toJson() => {
        'id': _clip(id, 64),
        'title': _clip(title, 80),
        'subtitle': _clip(subtitle, 100),
        'deepLink': _clip(deepLink, 512),
        'updatedAtMs': updatedAtMs,
      };
}

/// Flutter -> iOS App Group 桌面小组件快照同步桥接
///
/// 仅在 iOS 平台将最多 3 条用户本地脱敏记录同步至 `com.deepcloud.mobile/widget_snapshot`；
/// 其余平台（Android/桌面端/Web）静默返回，不抛出平台通道异常。
class IosWidgetSnapshotBridge {
  IosWidgetSnapshotBridge._();

  static const MethodChannel _channel = MethodChannel('com.deepcloud.mobile/widget_snapshot');
  static const int maxSnapshotEntries = 3;

  @visibleForTesting
  static bool? debugIsIosOverride;

  static bool get _isIos => debugIsIosOverride ?? (!kIsWeb && Platform.isIOS);

  /// 构造裁剪与脱敏后的标准 JSON 载荷
  static String encodeSnapshotPayload(List<WidgetSnapshotEntry> entries) {
    final capped = entries.take(maxSnapshotEntries).map((e) => e.toJson()).toList();
    return jsonEncode({
      'version': 1,
      'items': capped,
    });
  }

  /// 同步最近记录快照至 iOS WidgetKit 共享容器
  static Future<bool> syncRecentItems(List<WidgetSnapshotEntry> entries) async {
    if (!_isIos) return false;
    final payload = encodeSnapshotPayload(entries);
    try {
      await _channel.invokeMethod<void>('syncSnapshot', {'payload': payload});
      return true;
    } catch (_) {
      return false;
    }
  }
}
