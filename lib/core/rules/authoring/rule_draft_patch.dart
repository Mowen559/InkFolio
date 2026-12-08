import 'rule_content.dart';
import 'authoring_report.dart';

class RuleDraftPatch {
  static Map<String, dynamic> apply(Map<String, dynamic> rule, String baseHash, List<dynamic> ops) {
    final hash = RuleContent.hash(rule);
    if (hash != baseHash) throw const AuthoringFailure('CONTENT_CONFLICT', '草稿基线已变化，请重新读取');
    if (ops.isEmpty || ops.length > 64) throw const AuthoringFailure('INVALID_PATCH', '补丁需包含 1–64 个操作');
    final copy = RuleContent.copy(rule);
    final paths = <String>[];
    for (final raw in ops) {
      if (raw is! Map) throw const AuthoringFailure('INVALID_PATCH', '补丁必须为对象');
      final op = Map<String, dynamic>.from(raw);
      final path = '${op['path'] ?? ''}';
      final parts = _parts(path);
      if (['id', 'rule_id', 'kind', 'engine', 'schemaVersion', 'dslContract'].contains(parts.first) ||
          (parts.first == 'app' && (parts.length == 1 || parts[1] == 'id'))) {
        throw const AuthoringFailure('IDENTITY_CHANGE', '补丁不能修改规则身份或协议');
      }
      dynamic parent = copy;
      for (final part in parts.take(parts.length - 1)) {
        parent = _read(parent, part);
      }
      _apply(parent, parts.last, op);
      if (op['op'] != 'test') paths.add(path);
    }
    return {
      'rule': copy,
      'baseHash': hash,
      'changedPaths': paths,
      'diff': paths.map((p) => {'path': p}).toList(),
      ...AuthoringReport.validate(copy),
    };
  }

  static List<String> _parts(String path) {
    if (!path.startsWith('/') || path == '/') throw const AuthoringFailure('INVALID_PATCH_PATH', '必须指定非根 JSON Pointer');
    final parts = path.substring(1).split('/').map((p) {
      if (RegExp(r'~[^01]|~$').hasMatch(p)) throw const AuthoringFailure('INVALID_PATCH_PATH', 'JSON Pointer 转义无效');
      return p.replaceAll('~1', '/').replaceAll('~0', '~');
    }).toList();
    if (parts.any((p) => ['__proto__', 'constructor', 'prototype'].contains(p))) {
      throw const AuthoringFailure('INVALID_PATCH_PATH', '不允许的对象路径');
    }
    return parts;
  }

  static int _index(String key, int length, {bool add = false}) {
    final i = key == '-' && add
        ? length
        : RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(key)
            ? int.tryParse(key)
            : null;
    if (i == null || i < 0 || i > length || (!add && i == length)) {
      throw const AuthoringFailure('INVALID_PATCH_PATH', '数组索引不存在');
    }
    return i;
  }

  static dynamic _read(dynamic parent, String key) {
    if (parent is Map && parent.containsKey(key)) return parent[key];
    if (parent is List) return parent[_index(key, parent.length)];
    throw const AuthoringFailure('INVALID_PATCH_PATH', '补丁路径不存在');
  }

  static void _apply(dynamic parent, String key, Map<String, dynamic> op) {
    final action = op['op'];
    if (!['add', 'remove', 'replace', 'test'].contains(action)) {
      throw const AuthoringFailure('INVALID_PATCH', '不支持的补丁操作');
    }
    if (action != 'remove' && !op.containsKey('value')) throw const AuthoringFailure('INVALID_PATCH', '补丁缺少 value');
    if (action == 'test') {
      if (RuleContent.canonical(_read(parent, key)) != RuleContent.canonical(op['value'])) {
        throw const AuthoringFailure('PATCH_TEST_FAILED', '补丁前置断言失败');
      }
    } else if (parent is Map) {
      if (action != 'add') _read(parent, key);
      if (action == 'remove') {
        parent.remove(key);
      } else {
        parent[key] = op['value'];
      }
    } else if (parent is List) {
      final i = _index(key, parent.length, add: action == 'add');
      if (action == 'add') {
        parent.insert(i, op['value']);
      } else if (action == 'remove') {
        parent.removeAt(i);
      } else {
        parent[i] = op['value'];
      }
    } else {
      throw const AuthoringFailure('INVALID_PATCH_PATH', '补丁父节点不是对象或数组');
    }
  }
}
