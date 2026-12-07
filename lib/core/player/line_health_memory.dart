/// 多线路历史健康度与首帧起播偏好记忆 (LineHealthMemory)
///
/// 避免每次进入选集/切集都无差别并发赛马：
/// - 优先推荐近期首帧成功、耗时低的线路与主机；
/// - 降权最近失败/超时的线路，从而让 Top-1 直启策略命中率最大化。
class LineHealthRecord {
  int successCount = 0;
  int failureCount = 0;
  int lastLatencyMs = 0;
  DateTime updatedAt = DateTime.fromMillisecondsSinceEpoch(0);
}

class LineHealthMemory {
  LineHealthMemory._();
  static final LineHealthMemory instance = LineHealthMemory._();

  final Map<String, LineHealthRecord> _records = <String, LineHealthRecord>{};

  static String buildKey({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final host = Uri.tryParse(url ?? '')?.host.toLowerCase() ?? '';
    return '${(ruleTitle ?? '').trim()}|${lineLabel.trim()}|$host';
  }

  void recordSuccess({
    String? ruleTitle,
    required String lineLabel,
    String? url,
    int latencyMs = 300,
  }) {
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records.putIfAbsent(key, LineHealthRecord.new);
    rec.successCount++;
    rec.lastLatencyMs = latencyMs;
    rec.updatedAt = DateTime.now();
    _trimIfNeeded();
  }

  void recordFailure({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records.putIfAbsent(key, LineHealthRecord.new);
    rec.failureCount++;
    rec.updatedAt = DateTime.now();
    _trimIfNeeded();
  }

  /// 计算历史健康加减分：
  /// - 近期成功 +400 ~ +700 分；
  /// - 连续失败或极慢惩罚 -600 分，避免再次作为 Top-1 首选。
  int scoreBonus({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records[key];
    if (rec == null) return 0;
    final ageMinutes = DateTime.now().difference(rec.updatedAt).inMinutes;
    if (ageMinutes > 180) return 0;
    if (rec.failureCount > rec.successCount) {
      return -600;
    }
    var bonus = 400;
    if (rec.lastLatencyMs > 0 && rec.lastLatencyMs < 800) {
      bonus += 250;
    }
    return bonus;
  }

  void clear() => _records.clear();

  void _trimIfNeeded() {
    if (_records.length <= 256) return;
    final oldestKey = _records.entries
        .reduce((a, b) => a.value.updatedAt.isBefore(b.value.updatedAt) ? a : b)
        .key;
    _records.remove(oldestKey);
  }
}
