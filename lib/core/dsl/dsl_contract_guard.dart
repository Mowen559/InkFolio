import 'dart:convert';
import 'generated_contracts.g.dart';

class DslContractGuard {
  static List<String> output(dynamic value, dynamic contract) {
    if (contract == null || contract == '') return [];
    if (utf8.encode(jsonEncode(value)).length > 1024 * 1024) return ['CONTRACT_BUDGET_EXCEEDED'];
    dynamic schema = contract;
    if (contract is String) {
      final array = contract.endsWith('[]');
      final name = array ? contract.substring(0, contract.length - 2) : contract;
      schema = (dslContractCatalog['outputs'] as Map)[name];
      if (schema == null) return ['未知的输出契约 "$contract"'];
      if (array) schema = {'type': 'array', 'items': schema};
    }
    return shape(value, schema);
  }

  static bool _type(dynamic value, dynamic type) {
    if (type is List) return type.any((t) => _type(value, t));
    return switch (type) {
      'string' => value is String,
      'number' => value is num && value.isFinite,
      'integer' => value is int,
      'boolean' => value is bool,
      'array' => value is List,
      'object' => value is Map,
      'null' => value == null,
      _ => false,
    };
  }

  static List<String> shape(dynamic value, dynamic raw, [String path = r'$', int depth = 0]) {
    if (raw is String) raw = {'type': raw};
    if (raw is! Map || depth > 32) return ['$path: INVALID_CONTRACT_SCHEMA'];
    if (raw['anyOf'] is List) {
      return (raw['anyOf'] as List).any((branch) => shape(value, branch, path, depth + 1).isEmpty)
          ? [] : ['$path: no matching output variant'];
    }
    if (raw['type'] != null && !_type(value, raw['type'])) return ['$path: type ${raw['type']}'];
    final errors = <String>[];
    if (raw['enum'] is List && !(raw['enum'] as List).contains(value)) errors.add('$path: enum');
    if (value is String && raw['minLength'] is num && value.trim().length < raw['minLength']) errors.add('$path: empty');
    if (value is List) {
      if (value.length > 10000) return ['$path: CONTRACT_BUDGET_EXCEEDED'];
      if (raw['items'] != null) {
        for (var i = 0; i < value.length; i++) {
          errors.addAll(shape(value[i], raw['items'], '$path[$i]', depth + 1));
        }
      }
    } else if (value is Map) {
      for (final key in (raw['required'] as List? ?? const [])) {
        if (!value.containsKey(key) || (value[key] == null && key != 'data')) errors.add('$path.$key: required');
      }
      final properties = raw['properties'] as Map? ?? const {};
      for (final key in properties.keys) {
        if (value.containsKey(key)) errors.addAll(shape(value[key], properties[key], '$path.$key', depth + 1));
      }
      if (raw['additionalProperties'] == false) {
        for (final key in value.keys) {
          if (!properties.containsKey(key)) errors.add('$path.$key: unknown');
        }
      }
    }
    return errors;
  }

  static void requireValid(List<String> errors, String code) {
    if (errors.isNotEmpty) throw FormatException('$code: ${errors.first}');
  }
}
