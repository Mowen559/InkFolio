/// 跨同步/合流链路统一的毫秒时间戳与版本仲裁助手
class SyncTimestampHelper {
  SyncTimestampHelper._();

  /// 按优先级从候选列名列表中提取第一个正整数时间戳（跳过 `null` 与 `<= 0` 的默认零值列）
  static int pickTimestamp(Map<dynamic, dynamic> row, List<String> keys) {
    for (final key in keys) {
      final raw = row[key];
      final val = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '') ?? 0;
      if (val > 0) return val;
    }
    return 0;
  }

  /// 从候选列名列表中提取最大正整数时间戳（用于 `hk_storage` 等历史双列独立写入场景）
  static int maxTimestamp(Map<dynamic, dynamic> row, List<String> keys) {
    var best = 0;
    for (final key in keys) {
      final raw = row[key];
      final val = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '') ?? 0;
      if (val > best) best = val;
    }
    return best;
  }

  /// 语义版本 / 数字版本对比（返回 >0 表示 v1 > v2）
  static int compareVersions(String v1, String v2) {
    final p1 = v1.replaceAll(RegExp(r'^v', caseSensitive: false), '').trim().split('.');
    final p2 = v2.replaceAll(RegExp(r'^v', caseSensitive: false), '').trim().split('.');
    final maxLen = p1.length > p2.length ? p1.length : p2.length;
    for (var i = 0; i < maxLen; i++) {
      final n1 = i < p1.length ? (int.tryParse(p1[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0) : 0;
      final n2 = i < p2.length ? (int.tryParse(p2[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0) : 0;
      if (n1 > n2) return 1;
      if (n1 < n2) return -1;
    }
    return 0;
  }

  /// 判断远端规则快照是否应被本地较新或同时间戳更高版本规则拒收（防止陈旧或零时间戳快照覆写）
  static bool shouldRejectRemoteRule({
    required int localUpdated,
    required int remoteUpdated,
    String localVersion = '',
    String remoteVersion = '',
    bool rejectOnTie = false,
  }) {
    if (localUpdated <= 0) return false;
    if (remoteUpdated <= 0) return true;
    if (localUpdated > remoteUpdated) return true;
    if (localUpdated == remoteUpdated) {
      final localVer = localVersion.trim();
      final remoteVer = remoteVersion.trim();
      if (localVer.isNotEmpty && remoteVer.isNotEmpty) {
        final cmp = compareVersions(localVer, remoteVer);
        if (cmp > 0) return true;
        if (cmp < 0) return false;
      }
      return rejectOnTie;
    }
    return false;
  }
}
