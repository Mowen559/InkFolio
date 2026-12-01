import 'dart:convert';
import '../database/app_database.dart';
import 'rule_cloud_paste_resolver.dart';

/// 剪贴板导入成功 30 分钟持久化冷却器（跨客户端重启生效；忽略不冷却）
class ClipboardImportCooldown {
  ClipboardImportCooldown._();

  static const String _storageKey = '__clipboard_import_cooldown__';
  static const Duration defaultTtl = Duration(minutes: 30);

  static String _hashText(String text) {
    var hash = 0;
    for (var i = 0; i < text.length; i++) {
      hash = ((hash << 5) - hash + text.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    return hash.toString();
  }

  static List<String> extractKeys(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];
    final keys = <String>{'h:${_hashText(trimmed)}'};
    for (final m in RuleCloudPasteResolver.anyCloudShortReg.allMatches(trimmed)) {
      final token = m.group(0)?.trim().toLowerCase() ?? '';
      if (token.isNotEmpty) keys.add('c:$token');
    }
    return keys.toList();
  }

  static Future<Map<String, int>> _loadActive(int nowMs) async {
    final raw = await AppDatabase.instance.getVar(_storageKey);
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final active = <String, int>{};
      var pruned = false;
      decoded.forEach((k, v) {
        final exp = v is int ? v : int.tryParse('$v') ?? 0;
        if (exp > nowMs) {
          active['$k'] = exp;
        } else {
          pruned = true;
        }
      });
      if (pruned) {
        await AppDatabase.instance.putVar(_storageKey, jsonEncode(active));
      }
      return active;
    } catch (_) {
      return {};
    }
  }

  static Future<void> recordImported(
    String rawText, {
    Duration ttl = defaultTtl,
    DateTime? now,
  }) async {
    final keys = extractKeys(rawText);
    if (keys.isEmpty) return;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final store = await _loadActive(nowMs);
    final expireAt = nowMs + ttl.inMilliseconds;
    for (final k in keys) {
      store[k] = expireAt;
    }
    await AppDatabase.instance.putVar(_storageKey, jsonEncode(store));
  }

  static Future<bool> isInCooldown(String rawText, {DateTime? now}) async {
    final keys = extractKeys(rawText);
    if (keys.isEmpty) return false;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final store = await _loadActive(nowMs);
    return keys.any((k) => (store[k] ?? 0) > nowMs);
  }
}
