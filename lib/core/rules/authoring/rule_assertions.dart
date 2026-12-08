import 'rule_content.dart';

class RuleAssertions {
  static dynamic _field(dynamic value, String path) {
    final parts = path.startsWith('/')
        ? path.substring(1).split('/').map((s) => s.replaceAll('~1', '/').replaceAll('~0', '~')).toList()
        : path.split('.');
    dynamic current = value;
    for (final p in parts) {
      if (current is Map) {
        current = current[p];
      } else if (current is List && int.tryParse(p) != null) {
        final i = int.parse(p);
        current = i >= 0 && i < current.length ? current[i] : null;
      } else {
        return null;
      }
    }
    return current;
  }

  static List<Map<String, dynamic>> check(dynamic data, Map<String, dynamic> spec, Map<String, dynamic> prior) {
    const allowed = {
      'minItems',
      'requiredFields',
      'allowedUrlSchemes',
      'contains',
      'distinctFromCase',
      'identityField'
    };
    if (spec.keys.any((k) => !allowed.contains(k))) throw const AuthoringFailure('ASSERTION_UNSUPPORTED', '存在不支持的断言');
    final rows = data is List
        ? data
        : data == null
            ? <dynamic>[]
            : [data];
    final issues = <Map<String, dynamic>>[];
    void issue(String code, dynamic expected, dynamic actual, [String? path]) => issues.add({
          'code': code,
          'severity': 'error',
          'expected': expected,
          'actual': actual,
          'path': path,
          'line': null,
          'column': null
        });
    if (spec.containsKey('minItems')) {
      final n = spec['minItems'];
      if (n is! int || n < 0) throw const AuthoringFailure('INVALID_ASSERTION', 'minItems 必须为非负整数');
      if (rows.length < n) issue('ASSERT_MIN_ITEMS', n, rows.length);
    }
    if (spec['requiredFields'] != null) {
      if (spec['requiredFields'] is! List) throw const AuthoringFailure('INVALID_ASSERTION', 'requiredFields 必须为数组');
      for (final f in spec['requiredFields'] as List) {
        if (f is! String) throw const AuthoringFailure('INVALID_ASSERTION', '字段路径必须为字符串');
        for (var i = 0; i < rows.length; i++) {
          final v = _field(rows[i], f);
          if (v == null || v == '') issue('ASSERT_REQUIRED_FIELD', 'nonempty', v, '/$i/$f');
        }
      }
    }
    if (spec['allowedUrlSchemes'] != null) {
      if (spec['allowedUrlSchemes'] is! List) {
        throw const AuthoringFailure('INVALID_ASSERTION', 'allowedUrlSchemes 必须为数组');
      }
      for (var i = 0; i < rows.length; i++) {
        final url = _field(rows[i], 'url')?.toString() ?? '';
        final scheme = Uri.tryParse(url)?.scheme;
        if (!(spec['allowedUrlSchemes'] as List).contains(scheme)) {
          issue('ASSERT_URL_SCHEME', spec['allowedUrlSchemes'], scheme, '/$i/url');
        }
      }
    }
    if (spec['contains'] != null) {
      final contains = RuleContent.decode(spec['contains']);
      if (contains == null || contains['field'] is! String || !contains.containsKey('value')) {
        throw const AuthoringFailure('INVALID_ASSERTION', 'contains 需要 field 与 value');
      }
      if (!rows.any(
          (r) => RuleContent.canonical(_field(r, contains['field'])) == RuleContent.canonical(contains['value']))) {
        issue('ASSERT_CONTAINS', contains, rows.length);
      }
    }
    if (spec['distinctFromCase'] != null) {
      final field = spec['identityField'];
      final before = prior[spec['distinctFromCase']];
      if (field is! String || field.isEmpty || before is! List) {
        throw const AuthoringFailure('ASSERTION_UNSUPPORTED', '翻页断言需已运行用例和明确身份字段');
      }
      final a = before.map((v) => _field(v, field)).toList();
      final b = rows.map((v) => _field(v, field)).toList();
      if ([...a, ...b].any((v) => v == null)) throw const AuthoringFailure('ASSERTION_UNSUPPORTED', '翻页结果缺少指定身份字段');
      if (RuleContent.canonical(a) == RuleContent.canonical(b)) {
        issue('ASSERT_DUPLICATE_PAGE', 'different item identities', b);
      }
    }
    return issues;
  }
}
