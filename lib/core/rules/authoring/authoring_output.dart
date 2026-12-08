import 'dart:convert';

class AuthoringOutput {
  static String redact(String text) =>
      text.replaceAll(RegExp(r'Bearer\s+[^\s"\x27,;<>]+', caseSensitive: false), 'Bearer [REDACTED]').replaceAllMapped(
          RegExp(r'(authorization|cookie|set-cookie|pairingToken|access_token|token)\s*[:=]\s*([^\r\n]+)',
              caseSensitive: false),
          (m) => '${m[1]}=[REDACTED]');
  static dynamic safe(dynamic value, [int depth = 0]) {
    if (depth > 24) return '[TRUNCATED_DEPTH]';
    if (value is String) {
      final s = redact(value);
      return s.length > 8192 ? '${s.substring(0, 8192)}[TRUNCATED]' : s;
    }
    if (value is Map) {
      return {
        for (final e in value.entries)
          '${e.key}':
              RegExp(r'^(authorization|cookie|set-cookie|pairingToken|token|access_token)$', caseSensitive: false)
                      .hasMatch('${e.key}')
                  ? '[REDACTED]'
                  : safe(e.value, depth + 1)
      };
    }
    if (value is List) return value.take(200).map((v) => safe(v, depth + 1)).toList();
    return value;
  }

  static Map<String, dynamic> bounded(Map<String, dynamic> raw) {
    final out = Map<String, dynamic>.from(safe(raw) as Map);
    var length = utf8.encode(jsonEncode(out)).length;
    if (length <= 65536) return {...out, if (jsonEncode(out) != jsonEncode(raw)) 'truncatedOrRedacted': true};
    for (final key in ['data', 'items', 'logs', 'cases']) {
      if (out[key] is List) out[key] = (out[key] as List).take(key == 'cases' ? 8 : 10).map((v) => safe(v)).toList();
      length = utf8.encode(jsonEncode(out)).length;
      if (length <= 60000) break;
    }
    if (utf8.encode(jsonEncode(out)).length > 60000) {
      for (final key in ['data', 'items', 'logs', 'cases']) {
        if (out.containsKey(key)) out[key] = {'omitted': true, 'reason': 'OUTPUT_BUDGET'};
      }
    }
    return {...out, 'truncated': true, 'outputLimitBytes': 65536};
  }
}
