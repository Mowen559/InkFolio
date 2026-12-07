import 'dart:convert';

/// 通用三态单规则覆盖配置工具（null = 跟随全局 / true = 强制开启 / false = 强制关闭）
class RuleOverrideHelpers {
  RuleOverrideHelpers._();

  static Map<String, bool> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String, bool>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, bool>{};
      final out = <String, bool>{};
      decoded.forEach((k, v) {
        final key = k.toString().trim();
        if (key.isEmpty) return;
        if (v is bool) {
          out[key] = v;
        } else if (v is String) {
          if (v == 'true' || v == '1') out[key] = true;
          if (v == 'false' || v == '0') out[key] = false;
        }
      });
      return out;
    } catch (_) {
      return <String, bool>{};
    }
  }

  static bool resolve(
    Map<String, bool> overrides,
    bool globalFallback,
    String? ruleTitleOrId,
  ) {
    final key = ruleTitleOrId?.trim() ?? '';
    if (key.isNotEmpty && overrides.containsKey(key)) {
      return overrides[key]!;
    }
    return globalFallback;
  }

  static bool? getOverride(Map<String, bool> overrides, String? ruleTitleOrId) {
    final key = ruleTitleOrId?.trim() ?? '';
    if (key.isEmpty) return null;
    return overrides[key];
  }

  static Map<String, bool>? applySingle(
    Map<String, bool> current,
    String ruleTitleOrId,
    bool? enabled,
  ) {
    final key = ruleTitleOrId.trim();
    if (key.isEmpty) return null;
    final next = Map<String, bool>.from(current);
    if (enabled == null) {
      if (!next.containsKey(key)) return null;
      next.remove(key);
    } else {
      if (next[key] == enabled) return null;
      next[key] = enabled;
    }
    return next;
  }

  static Map<String, bool>? applyBatch(
    Map<String, bool> current,
    Map<String, bool?> updates,
  ) {
    if (updates.isEmpty) return null;
    final next = Map<String, bool>.from(current);
    var changed = false;
    updates.forEach((rawKey, enabled) {
      final key = rawKey.trim();
      if (key.isEmpty) return;
      if (enabled == null) {
        if (next.remove(key) != null) changed = true;
      } else if (next[key] != enabled) {
        next[key] = enabled;
        changed = true;
      }
    });
    return changed ? next : null;
  }
}
