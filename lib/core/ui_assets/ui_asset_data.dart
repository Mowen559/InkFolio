import 'dart:convert';
import '../rules/authoring/rule_content.dart';
import '../agent/generated_ui_assets.g.dart';

class UiAssetData {
  static final Map<String, dynamic> generated =
      jsonDecode(kGeneratedUiAssetsJson) as Map<String, dynamic>;
  static List<Map<String, dynamic>> builtins() =>
      (copy(generated)['assets'] as List).cast<Map<String, dynamic>>();
  static Map<String, dynamic> copy(Map value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
  static String digest(dynamic value) {
    var hash = 2166136261;
    for (final byte in utf8.encode(RuleContent.canonical(value))) {
      hash = ((hash ^ byte) * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static int bytes(dynamic value) => utf8.encode(jsonEncode(value)).length;
  static Never fail(String code, String message,
          [Map<String, dynamic>? data]) =>
      throw AuthoringFailure(code, message, data);
  static Map<String, dynamic>? icon(String raw) {
    final key = raw
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^hiker://images/'), '')
        .split(RegExp(r'[?#]'))
        .first
        .replaceFirst(RegExp(r'\.(png|jpg|webp|svg)$'), '');
    for (final icon in generated['icons'] as List) {
      if (icon['id'] == key ||
          (icon['aliases'] as List).any((a) => '$a'.toLowerCase() == key)) {
        return copy(icon as Map);
      }
    }
    return null;
  }

  static List<Map<String, dynamic>> validateParameters(
      Map asset, Map<String, dynamic> values) {
    final schema = asset['parameters'] as Map? ?? {},
        props = schema['properties'] as Map? ?? {};
    final issues = <Map<String, dynamic>>[];
    void issue(String key, String code) =>
        issues.add({'path': '/$key', 'code': code});
    for (final key in schema['required'] as List? ?? []) {
      if (!values.containsKey(key)) issue('$key', 'REQUIRED_PARAMETER');
    }
    for (final entry in values.entries) {
      final rule = props[entry.key] as Map?;
      if (rule == null) {
        if (asset['schemaCoverage'] == 'complete' &&
            schema['additionalProperties'] == false) {
          issue(entry.key, 'UNKNOWN_PARAMETER');
        }
        continue;
      }
      final v = entry.value;
      final type = v is List
          ? 'array'
          : v is Map
              ? 'object'
              : v is String
                  ? 'string'
                  : v is bool
                      ? 'boolean'
                      : v is num
                          ? 'number'
                          : 'null';
      final rawTypes = rule['type'];
      final types = rawTypes is List ? rawTypes : [rawTypes];
      if (rawTypes != null &&
          !types.contains(type) &&
          !(types.contains('integer') && v is int)) {
        issue(entry.key, 'PARAMETER_TYPE');
      }
      if (rule['enum'] is List && !(rule['enum'] as List).contains(v)) {
        issue(entry.key, 'PARAMETER_ENUM');
      }
      if (v is num &&
          ((rule['minimum'] is num && v < rule['minimum']) ||
              (rule['maximum'] is num && v > rule['maximum']))) {
        issue(entry.key, 'PARAMETER_RANGE');
      }
    }
    return issues;
  }
}
