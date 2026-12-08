import 'dart:convert';
import 'package:crypto/crypto.dart';

class AuthoringFailure implements Exception {
  final String code;
  final String message;
  final Map<String, dynamic>? data;
  const AuthoringFailure(this.code, this.message, [this.data]);
  @override
  String toString() => '$code: $message';
}

/// 跨 JS / Dart 的规范 JSON；不改脚本文本，不产生随机身份。
class RuleContent {
  static const contract = 'rule-authoring-v1';
  static const maxBytes = 4 * 1024 * 1024;
  static String canonical(dynamic value, [int depth = 0]) {
    if (depth > 128) throw const AuthoringFailure('INPUT_TOO_DEEP', 'JSON 嵌套超限');
    if (value == null || value is String || value is bool) return jsonEncode(value);
    if (value is num) {
      if (!value.isFinite || (value == value.truncateToDouble() && value.abs() > 9007199254740991)) {
        throw const AuthoringFailure('UNSAFE_JSON_NUMBER', '数字超出跨端精确范围');
      }
      if (value == 0) return '0';
      if (value == value.truncateToDouble()) return value.toInt().toString();
      return value.toString().replaceFirstMapped(RegExp(r'e([+-]?)0+(\d+)'), (m) => 'e${m[1]}${m[2]}');
    }
    if (value is List) return '[${value.map((v) => canonical(v, depth + 1)).join(',')}]';
    if (value is Map) {
      if (value.keys.any((k) => k is! String)) throw const AuthoringFailure('INVALID_JSON_VALUE', '对象键必须为字符串');
      final keys = value.keys.cast<String>().toList()..sort();
      return '{${keys.map((k) => '${jsonEncode(k)}:${canonical(value[k], depth + 1)}').join(',')}}';
    }
    throw const AuthoringFailure('INVALID_JSON_VALUE', '不支持的 JSON 值');
  }

  static String hash(dynamic value) {
    final bytes = utf8.encode(canonical(value));
    if (bytes.length > maxBytes) throw const AuthoringFailure('INPUT_TOO_LARGE', '规则超过 4 MiB 限制');
    return 'sha256:${sha256.convert(bytes)}';
  }

  static Map<String, dynamic>? decode(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      try {
        return decode(jsonDecode(raw));
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Map<String, dynamic> copy(Map<String, dynamic> raw) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(raw)) as Map);
}
