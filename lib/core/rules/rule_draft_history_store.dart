import 'dart:convert';
import 'dart:io';

/// 规则草稿本地历史快照条目
class RuleDraftSnapshot {
  final String id;
  final int savedAtMs;
  final String title;
  final String json;

  const RuleDraftSnapshot({
    required this.id,
    required this.savedAtMs,
    required this.title,
    required this.json,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'savedAtMs': savedAtMs,
        'title': title,
        'json': json,
      };

  static RuleDraftSnapshot? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final jsonText = raw['json']?.toString() ?? '';
    if (jsonText.isEmpty) return null;
    return RuleDraftSnapshot(
      id: raw['id']?.toString() ?? '',
      savedAtMs: (raw['savedAtMs'] as num?)?.toInt() ?? 0,
      title: raw['title']?.toString() ?? '未命名规则',
      json: jsonText,
    );
  }
}

/// 规则编辑本地自动防丢草稿快照存储（环形保留最近 10 份）
class RuleDraftHistoryStore {
  static const int maxSnapshots = 10;
  static final Map<String, List<RuleDraftSnapshot>> _memoryFallback = {};
  static Directory? directoryOverride;

  static String scopeKey({String? ruleId, String? title}) {
    final raw = (ruleId != null && ruleId.trim().isNotEmpty)
        ? ruleId.trim()
        : ((title != null && title.trim().isNotEmpty) ? title.trim() : '__new__');
    return raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-\u4e00-\u9fa5]'), '_');
  }

  static File _resolveFile(String key) {
    final dir = directoryOverride ??
        Directory('${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_rule_draft_history');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$key.json');
  }

  static List<RuleDraftSnapshot> load(String key) {
    try {
      final file = _resolveFile(key);
      if (!file.existsSync()) return _memoryFallback[key] ?? const [];
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return const [];
      final list = decoded
          .map(RuleDraftSnapshot.fromJson)
          .whereType<RuleDraftSnapshot>()
          .toList();
      _memoryFallback[key] = list;
      return list;
    } catch (_) {
      return _memoryFallback[key] ?? const [];
    }
  }

  static List<RuleDraftSnapshot> record(
    String key, {
    required String title,
    required String jsonText,
  }) {
    if (jsonText.trim().isEmpty) return load(key);
    final current = load(key);
    if (current.isNotEmpty && current.first.json == jsonText) return current;
    final snap = RuleDraftSnapshot(
      id: '${DateTime.now().millisecondsSinceEpoch}_${current.length}',
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
      title: title.trim().isEmpty ? '未命名规则' : title.trim(),
      json: jsonText,
    );
    final next = [snap, ...current].take(maxSnapshots).toList();
    _memoryFallback[key] = next;
    try {
      _resolveFile(key).writeAsStringSync(
        jsonEncode(next.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // 文件系统只读时降级为内存快照
    }
    return next;
  }

  static void clear(String key) {
    _memoryFallback.remove(key);
    try {
      final file = _resolveFile(key);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
