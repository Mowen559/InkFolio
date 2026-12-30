import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 多线路历史健康度与首帧起播偏好记忆 (LineHealthMemory)
///
/// 持久化单键有界画像（`__dc_line_quality_profile_v1`）：
/// - 全局上限 256 条 / 单规则上限 24 条；
/// - 连续失败 7 天自动平反清理，正常记录 30 天未命中清理；
/// - 权重按时间衰减：0~3天 100%、3~14天 50%、14~30天 25%；
/// - 写入 3 秒防抖批量落盘，仅影响起播前排序，绝不参与播后自动切线。
class LineHealthRecord {
  int successCount = 0;
  int failureCount = 0;
  int lastLatencyMs = 0;
  int maxVideoWidth = 0;
  int maxVideoHeight = 0;
  int discontinuityBreaks = 0;
  DateTime updatedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, dynamic> toJson() => {
        's': successCount,
        'f': failureCount,
        'l': lastLatencyMs,
        'w': maxVideoWidth,
        'h': maxVideoHeight,
        'd': discontinuityBreaks,
        'u': updatedAt.millisecondsSinceEpoch,
      };

  static LineHealthRecord? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final ts = (raw['u'] as num?)?.toInt() ?? 0;
    if (ts <= 0) return null;
    return LineHealthRecord()
      ..successCount = (raw['s'] as num?)?.toInt() ?? 0
      ..failureCount = (raw['f'] as num?)?.toInt() ?? 0
      ..lastLatencyMs = (raw['l'] as num?)?.toInt() ?? 0
      ..maxVideoWidth = (raw['w'] as num?)?.toInt() ?? 0
      ..maxVideoHeight = (raw['h'] as num?)?.toInt() ?? 0
      ..discontinuityBreaks = (raw['d'] as num?)?.toInt() ?? 0
      ..updatedAt = DateTime.fromMillisecondsSinceEpoch(ts);
  }
}

class LineHealthMemory {
  LineHealthMemory._();
  static final LineHealthMemory instance = LineHealthMemory._();

  static const String storageKey = '__dc_line_quality_profile_v1';
  static const int maxGlobalEntries = 256;
  static const int maxEntriesPerRule = 24;
  static const Duration failureTtl = Duration(days: 7);
  static const Duration successTtl = Duration(days: 30);

  final Map<String, LineHealthRecord> _records = <String, LineHealthRecord>{};
  bool _loaded = false;
  Future<void>? _loadFuture;
  Timer? _persistTimer;
  Future<String?> Function(String key)? _readOverride;
  Future<void> Function(String key, String value)? _writeOverride;
  DateTime Function()? _nowOverride;

  DateTime get _now => _nowOverride?.call() ?? DateTime.now();

  static String buildKey({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final host = Uri.tryParse(url ?? '')?.host.toLowerCase() ?? '';
    return '${(ruleTitle ?? '').trim()}|${lineLabel.trim()}|$host';
  }

  static String _rulePrefixOfKey(String key) {
    final idx = key.indexOf('|');
    return idx >= 0 ? key.substring(0, idx) : '';
  }

  static bool _isExpired(LineHealthRecord rec, DateTime now) {
    final age = now.difference(rec.updatedAt);
    if (age.isNegative) return false;
    final isFailed = rec.failureCount > rec.successCount;
    return isFailed ? age > failureTtl : age > successTtl;
  }

  static double _decayFactor(Duration age) {
    if (age.inDays < 3) return 1.0;
    if (age.inDays < 14) return 0.5;
    if (age.inDays <= 30) return 0.25;
    return 0.0;
  }

  /// 懒加载磁盘持久化画像（自动裁剪过期记录）
  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final raw = await (_readOverride?.call(storageKey) ?? AppDatabase.instance.getVar(storageKey));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final now = _now;
          decoded.forEach((k, v) {
            final rec = LineHealthRecord.fromJson(v);
            if (rec != null && !_isExpired(rec, now)) {
              _records['$k'] = rec;
            }
          });
          _pruneAndTrim(now);
        }
      }
      _loaded = true;
    } catch (_) {
      _loaded = true;
    } finally {
      _loadFuture = null;
    }
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 3), () => unawaited(persistNow()));
  }

  /// 立即裁剪过期项并将当前有界画像批量落盘
  Future<void> persistNow() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _pruneAndTrim(_now);
    final payload = jsonEncode({for (final e in _records.entries) e.key: e.value.toJson()});
    try {
      await (_writeOverride?.call(storageKey, payload) ?? AppDatabase.instance.putVar(storageKey, payload));
    } catch (_) {}
  }

  void recordSuccess({
    String? ruleTitle,
    required String lineLabel,
    String? url,
    int latencyMs = 300,
  }) {
    final now = _now;
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records.putIfAbsent(key, LineHealthRecord.new);
    rec.successCount++;
    rec.lastLatencyMs = latencyMs;
    rec.updatedAt = now;
    _pruneAndTrim(now);
    _schedulePersist();
  }

  /// 回写实际解码出画后的物理分辨率，打破“仅看线路名字猜画质”的盲区
  void recordMeasuredResolution({
    String? ruleTitle,
    required String lineLabel,
    String? url,
    required int width,
    required int height,
    int discontinuityBreaks = 0,
  }) {
    if (width <= 0 || height <= 0) return;
    final now = _now;
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records.putIfAbsent(key, LineHealthRecord.new);
    if (width > rec.maxVideoWidth) rec.maxVideoWidth = width;
    if (height > rec.maxVideoHeight) rec.maxVideoHeight = height;
    if (discontinuityBreaks > rec.discontinuityBreaks) rec.discontinuityBreaks = discontinuityBreaks;
    rec.updatedAt = now;
    _pruneAndTrim(now);
    _schedulePersist();
  }

  void recordFailure({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final now = _now;
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records.putIfAbsent(key, LineHealthRecord.new);
    rec.failureCount++;
    rec.updatedAt = now;
    _pruneAndTrim(now);
    _schedulePersist();
  }

  /// 清理指定规则的全部画像（规则卸载/缓存清理联动）
  Future<void> clearRule(String ruleTitle) async {
    final target = ruleTitle.trim();
    if (target.isEmpty) return;
    final before = _records.length;
    _records.removeWhere((k, _) => _rulePrefixOfKey(k) == target);
    if (_records.length != before) await persistNow();
  }

  /// 计算历史健康与实测画质加减分（含时间衰减与 7 天失败自动平反）
  int scoreBonus({
    String? ruleTitle,
    required String lineLabel,
    String? url,
  }) {
    final key = buildKey(ruleTitle: ruleTitle, lineLabel: lineLabel, url: url);
    final rec = _records[key];
    if (rec == null) return 0;
    final now = _now;
    if (_isExpired(rec, now)) {
      _records.remove(key);
      return 0;
    }
    final decay = _decayFactor(now.difference(rec.updatedAt));
    if (decay <= 0) return 0;
    if (rec.failureCount > rec.successCount) return (-600 * decay).round();
    var bonus = 350;
    if (rec.lastLatencyMs > 0 && rec.lastLatencyMs < 800) {
      bonus += 150;
    } else if (rec.lastLatencyMs > 0 && rec.lastLatencyMs < 1500) {
      bonus += 60;
    }
    if (rec.maxVideoHeight >= 2160) {
      bonus += 550;
    } else if (rec.maxVideoHeight >= 1080) {
      bonus += 360;
    } else if (rec.maxVideoHeight >= 720) {
      bonus += 140;
    } else if (rec.maxVideoHeight > 0 && rec.maxVideoHeight <= 480) {
      bonus -= 220;
    }
    if (rec.discontinuityBreaks >= 3) bonus -= 180;
    return (bonus * decay).round();
  }

  int get recordCount => _records.length;

  void clear() {
    _persistTimer?.cancel();
    _persistTimer = null;
    _records.clear();
  }

  @visibleForTesting
  void configureForTest({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
    DateTime Function()? now,
  }) {
    clear();
    _loaded = false;
    _loadFuture = null;
    _readOverride = read;
    _writeOverride = write;
    _nowOverride = now;
  }

  void _pruneAndTrim(DateTime now) {
    _records.removeWhere((_, rec) => _isExpired(rec, now));

    // 单规则上限 24 条（淘汰最旧）
    final byRule = <String, List<MapEntry<String, LineHealthRecord>>>{};
    for (final entry in _records.entries) {
      byRule.putIfAbsent(_rulePrefixOfKey(entry.key), () => []).add(entry);
    }
    for (final list in byRule.values) {
      if (list.length <= maxEntriesPerRule) continue;
      list.sort((a, b) => a.value.updatedAt.compareTo(b.value.updatedAt));
      for (final drop in list.take(list.length - maxEntriesPerRule)) {
        _records.remove(drop.key);
      }
    }

    // 全局上限 256 条（淘汰最旧）
    if (_records.length > maxGlobalEntries) {
      final sorted = _records.entries.toList()
        ..sort((a, b) => a.value.updatedAt.compareTo(b.value.updatedAt));
      for (final drop in sorted.take(_records.length - maxGlobalEntries)) {
        _records.remove(drop.key);
      }
    }
  }
}
