import 'dart:async';
import 'package:flutter/foundation.dart';

/// 组级封面比例协调控制器 (CoverGroupAspectController)
///
/// 针对同一视觉分组内的多列海报卡片（如 `movie_3`、`pic_2`），统计已加载图片的真实比例，
/// 按多数派收敛出整组统一的 `AspectRatio` 并同步通知所有卡片，避免混排/异步加载导致瀑布流参差不齐。
class CoverGroupAspectController extends ValueNotifier<double> {
  final double defaultAspectRatio;
  final Map<String, double> _samples = {};
  bool _probeClaimed = false;

  CoverGroupAspectController({this.defaultAspectRatio = 0.72})
      : super(defaultAspectRatio);

  /// 组内是否已收到过比例样本
  bool get hasSamples => _samples.isNotEmpty;

  /// 同组只允许首张封面发起宽高探测，其余卡片直接跟随组级当前比例
  bool claimProbe() {
    if (_probeClaimed) return false;
    _probeClaimed = true;
    return true;
  }

  /// 首张探测失败/取消时释放占位，允许后续卡片重试
  void releaseProbe() {
    _probeClaimed = false;
  }

  /// 上报组内某张已加载图片的原始宽高比
  void reportRatio(String sampleKey, double rawRatio) {
    if (sampleKey.isEmpty || !rawRatio.isFinite || rawRatio <= 0) return;
    final prev = _samples[sampleKey];
    if (prev != null && (prev - rawRatio).abs() < 0.01) return;

    _samples[sampleKey] = rawRatio;
    final nextRatio = computeConsensusRatio(_samples.values, defaultAspectRatio);
    if ((nextRatio - value).abs() >= 0.01) {
      // 延迟到微任务更新，避免在 build/layout 阶段同步触发同组兄弟组件重建
      scheduleMicrotask(() {
        final latest = computeConsensusRatio(_samples.values, defaultAspectRatio);
        if ((latest - value).abs() >= 0.01) {
          value = latest;
        }
      });
    }
  }

  /// 计算一组样本的多数派统一宽高比
  @visibleForTesting
  static double computeConsensusRatio(
    Iterable<double> ratios,
    double defaultRatio,
  ) {
    final landscape = <double>[];
    final square = <double>[];
    int portraitCount = 0;

    for (final r in ratios) {
      if (!r.isFinite || r <= 0) continue;
      if (r >= 1.25) {
        landscape.add(r.clamp(1.25, 1.78));
      } else if (r <= 0.88) {
        portraitCount++;
      } else {
        square.add(r.clamp(0.88, 1.15));
      }
    }

    final total = landscape.length + square.length + portraitCount;
    if (total == 0) return defaultRatio;

    // 至少有 2 张横图且横图严格占多数时，才统一切换为横版比例，避免首张横图先加载导致整组闪跳
    if (landscape.length > portraitCount &&
        landscape.length > square.length &&
        landscape.length >= 2) {
      return _median(landscape);
    }

    if (square.length > portraitCount &&
        square.length > landscape.length &&
        square.length >= 2) {
      return _median(square);
    }

    // 竖图占多数、或横竖混排未形成绝对多数时，统一保持标准竖版海报比例
    return defaultRatio;
  }

  static double _median(List<double> values) {
    final sorted = List<double>.from(values)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) / 2.0;
  }
}

/// 组级封面比例控制器注册表（带 LRU 容量上限）
class CoverGroupAspectRegistry {
  CoverGroupAspectRegistry._();

  static final Map<String, CoverGroupAspectController> _controllers = {};
  static const int _maxEntries = 200;

  static CoverGroupAspectController obtain(
    String groupKey, {
    double defaultAspectRatio = 0.72,
  }) {
    final existing = _controllers.remove(groupKey);
    if (existing != null) {
      _controllers[groupKey] = existing;
      return existing;
    }
    if (_controllers.length >= _maxEntries) {
      final oldestKey = _controllers.keys.first;
      _controllers.remove(oldestKey)?.dispose();
    }
    final created = CoverGroupAspectController(
      defaultAspectRatio: defaultAspectRatio,
    );
    _controllers[groupKey] = created;
    return created;
  }

  @visibleForTesting
  static void clear() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
  }
}
