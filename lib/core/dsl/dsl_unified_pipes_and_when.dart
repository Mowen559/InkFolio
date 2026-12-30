import 'dart:convert';
import '../engine/html_parser.dart';
import 'dsl_unified_expr_engine.dart';

/// 统一 DSL v4 扩展管道（35+ 滤镜）与统一条件 AST 求值器（从 `dsl_unified_expr_engine.dart` 拆出，严守 ≤ 500 行）
class DslUnifiedPipesAndWhen {
  DslUnifiedPipesAndWhen._();

  static num _toNum(dynamic v) {
    if (v is num) return v;
    if (v is bool) return v ? 1 : 0;
    return num.tryParse(v?.toString().trim() ?? '') ?? 0;
  }

  static List<String> _parsePipeArgs(String rawArgs) {
    final args = <String>[];
    final buf = StringBuffer();
    String? quote;
    for (var i = 0; i < rawArgs.length; i++) {
      final ch = rawArgs[i];
      if (quote != null) {
        if (ch == r'\' && i + 1 < rawArgs.length) {
          final nextCh = rawArgs[i + 1];
          if (nextCh == quote || nextCh == r'\') { buf.write(nextCh); i++; continue; }
        }
        if (ch == quote) { quote = null; continue; }
        buf.write(ch);
        continue;
      }
      if (ch == "'" || ch == '"') { quote = ch; continue; }
      if (ch == ',') { args.add(buf.toString().trim()); buf.clear(); continue; }
      buf.write(ch);
    }
    final last = buf.toString().trim();
    if (last.isNotEmpty || rawArgs.trim().endsWith("'") || rawArgs.trim().endsWith('"')) {
      args.add(last);
    }
    return args;
  }

  static String _decodeBasicHtml(String s) => s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  static dynamic applyExtendedPipe(dynamic rawValue, String pipeExpr, {String baseUrl = ''}) {
    final trimmed = pipeExpr.trim();
    final m = RegExp(r'^([a-zA-Z_][a-zA-Z0-9_]*)(?:\(([\s\S]*)\))?$').firstMatch(trimmed);
    if (m == null) return rawValue;
    final fn = m.group(1)!;
    final args = m.group(2) != null ? _parsePipeArgs(m.group(2)!) : const <String>[];
    String arg(int i, [String def = '']) => i < args.length ? args[i] : def;

    switch (fn) {
      case 'trim': return rawValue is String ? rawValue.trim() : rawValue;
      case 'lower': return '${rawValue ?? ''}'.toLowerCase();
      case 'upper': return '${rawValue ?? ''}'.toUpperCase();
      case 'toString': return rawValue == null ? '' : '$rawValue';
      case 'toNumber': return num.tryParse('${rawValue ?? ''}'.trim()) ?? 0;
      case 'toBool': return !DslUnifiedExprEngine.isEmptyFallback(rawValue) && rawValue != 0 && '$rawValue'.toLowerCase() != 'false';
      case 'not': return DslUnifiedExprEngine.isEmptyFallback(rawValue) || rawValue == 0;
      case 'urlEncode':
      case 'urlencode': return Uri.encodeComponent('${rawValue ?? ''}');
      case 'urlDecode': try { return Uri.decodeComponent('${rawValue ?? ''}'); } catch (_) { return '${rawValue ?? ''}'; }
      case 'htmlDecode': return _decodeBasicHtml('${rawValue ?? ''}');
      case 'resolveUrl': {
        final raw = '${rawValue ?? ''}'.trim();
        final b = args.isNotEmpty && arg(0).isNotEmpty ? arg(0) : baseUrl;
        return raw.isEmpty ? '' : HikerHtmlParser.resolveUrl(raw, b);
      }
      case 'default':
      case 'coalesce': return (rawValue == null || '$rawValue'.isEmpty) ? arg(0) : rawValue;
      case 'prefix': return '${arg(0)}${rawValue ?? ''}';
      case 'suffix': return '${rawValue ?? ''}${arg(0)}';
      case 'replace': return '${rawValue ?? ''}'.replaceAll(arg(0), arg(1));
      case 'regex': {
        final re = DslUnifiedExprEngine.compileSafeRegex(arg(0));
        if (re == null) return '';
        final hit = re.firstMatch('${rawValue ?? ''}');
        if (hit == null) return '';
        final grp = int.tryParse(arg(1, '1')) ?? 1;
        return grp <= hit.groupCount ? (hit.group(grp) ?? '') : (hit.group(0) ?? '');
      }
      case 'regexReplace': {
        final re = DslUnifiedExprEngine.compileSafeRegex(arg(0));
        return re != null ? '${rawValue ?? ''}'.replaceAll(re, arg(1)) : '${rawValue ?? ''}';
      }
      case 'split': return '${rawValue ?? ''}'.split(arg(0, ','));
      case 'join': return rawValue is List ? rawValue.join(arg(0, ',')) : '${rawValue ?? ''}';
      case 'slice': {
        final s = int.tryParse(arg(0, '0')) ?? 0;
        final e = args.length > 1 && arg(1).isNotEmpty ? int.tryParse(arg(1)) : null;
        if (rawValue is List) {
          final start = s < 0 ? (rawValue.length + s).clamp(0, rawValue.length) : s.clamp(0, rawValue.length);
          final end = e == null ? rawValue.length : (e < 0 ? (rawValue.length + e).clamp(start, rawValue.length) : e.clamp(start, rawValue.length));
          return rawValue.sublist(start, end);
        }
        final str = '${rawValue ?? ''}';
        final start = s < 0 ? (str.length + s).clamp(0, str.length) : s.clamp(0, str.length);
        final end = e == null ? str.length : (e < 0 ? (str.length + e).clamp(start, str.length) : e.clamp(start, str.length));
        return str.substring(start, end);
      }
      case 'length': return rawValue is List ? rawValue.length : (rawValue is String ? rawValue.length : (rawValue is Map ? rawValue.length : 0));
      case 'first': return rawValue is List && rawValue.isNotEmpty ? rawValue.first : rawValue;
      case 'last': return rawValue is List && rawValue.isNotEmpty ? rawValue.last : rawValue;
      case 'at': {
        final idx = int.tryParse(arg(0, '0')) ?? 0;
        return rawValue is List && idx >= 0 && idx < rawValue.length ? rawValue[idx] : null;
      }
      case 'keys': return rawValue is Map ? rawValue.keys.map((e) => '$e').toList() : const [];
      case 'values': return rawValue is Map ? rawValue.values.toList() : const [];
      case 'flatten': return rawValue is List ? rawValue.expand((e) => e is List ? e : [e]).toList() : const [];
      case 'reverse': return rawValue is List ? rawValue.reversed.toList() : '${rawValue ?? ''}'.split('').reversed.join();
      case 'unique': return rawValue is List ? rawValue.toSet().toList() : rawValue;
      case 'jsonParse': try { return rawValue is String ? jsonDecode(rawValue) : rawValue; } catch (_) { return null; }
      case 'jsonStringify': try { return jsonEncode(rawValue); } catch (_) { return 'null'; }
      case 'base64Encode': return base64.encode(utf8.encode('${rawValue ?? ''}'));
      case 'base64Decode': try { return utf8.decode(base64.decode('${rawValue ?? ''}'.trim())); } catch (_) { return ''; }
      case 'add': return _toNum(rawValue) + _toNum(arg(0, '0'));
      case 'sub': return _toNum(rawValue) - _toNum(arg(0, '0'));
      case 'mul': return _toNum(rawValue) * _toNum(arg(0, '1'));
      case 'div': { final d = _toNum(arg(0, '1')); return d == 0 ? 0 : _toNum(rawValue) / d; }
      case 'mod': { final d = _toNum(arg(0, '1')); return d == 0 ? 0 : _toNum(rawValue) % d; }
      case 'round': return _toNum(rawValue).round();
      case 'floor': return _toNum(rawValue).floor();
      case 'ceil': return _toNum(rawValue).ceil();
      case 'abs': return _toNum(rawValue).abs();
      case 'clamp': return _toNum(rawValue).clamp(_toNum(arg(0, '0')), _toNum(arg(1, '100')));
      default: return rawValue;
    }
  }

  static bool matchesUnifiedCondition(
    dynamic rawWhen,
    Map<String, dynamic> scope,
    dynamic Function(dynamic, Map<String, dynamic>) evalFn, {
    int depth = 0,
  }) {
    if (rawWhen == null) return true;
    if (depth > 6) return false;
    if (rawWhen is bool) return rawWhen;
    if (rawWhen is Map) {
      if (rawWhen['all'] is List) {
        return (rawWhen['all'] as List).every((c) => matchesUnifiedCondition(c, scope, evalFn, depth: depth + 1));
      }
      if (rawWhen['any'] is List) {
        return (rawWhen['any'] as List).any((c) => matchesUnifiedCondition(c, scope, evalFn, depth: depth + 1));
      }
      if (rawWhen.containsKey('not')) {
        return !matchesUnifiedCondition(rawWhen['not'], scope, evalFn, depth: depth + 1);
      }
    }
    final evaluated = evalFn(rawWhen, scope);
    if (evaluated is! Map) {
      if (evaluated is bool) return evaluated;
      if (evaluated is num) return evaluated != 0;
      if (evaluated is List) return evaluated.isNotEmpty;
      final s = '${evaluated ?? ''}'.trim().toLowerCase();
      return s.isNotEmpty && s != 'false' && s != '0' && s != 'null';
    }
    final val = evaluated['value'];
    final strVal = val == null ? '' : '$val';
    final numVal = num.tryParse(strVal.trim());
    if (evaluated.containsKey('eq') && strVal != '${evaluated['eq'] ?? ''}') return false;
    if (evaluated.containsKey('neq') && strVal == '${evaluated['neq'] ?? ''}') return false;
    if (evaluated.containsKey('gt') && !(numVal != null && numVal > _toNum(evaluated['gt']))) return false;
    if (evaluated.containsKey('gte') && !(numVal != null && numVal >= _toNum(evaluated['gte']))) return false;
    if (evaluated.containsKey('lt') && !(numVal != null && numVal < _toNum(evaluated['lt']))) return false;
    if (evaluated.containsKey('lte') && !(numVal != null && numVal <= _toNum(evaluated['lte']))) return false;
    if (evaluated.containsKey('startsWith') && !strVal.startsWith('${evaluated['startsWith'] ?? ''}')) return false;
    if (evaluated.containsKey('endsWith') && !strVal.endsWith('${evaluated['endsWith'] ?? ''}')) return false;
    if (evaluated.containsKey('in')) {
      final list = evaluated['in'];
      if (list is! List || !list.map((e) => '$e').contains(strVal)) return false;
    }
    if (evaluated.containsKey('contains')) {
      final needle = '${evaluated['contains'] ?? ''}';
      if (needle.isEmpty) return false;
      if (val is List ? !val.contains(evaluated['contains']) : !strVal.contains(needle)) return false;
    }
    if (evaluated.containsKey('regex')) {
      final re = DslUnifiedExprEngine.compileSafeRegex('${evaluated['regex'] ?? ''}', caseSensitive: false);
      if (re == null || !re.hasMatch(strVal)) return false;
    }
    final nonEmpty = val is List ? val.isNotEmpty : (val is Map ? val.isNotEmpty : strVal.trim().isNotEmpty);
    if (evaluated['notEmpty'] == true && !nonEmpty) return false;
    if (evaluated['empty'] == true && nonEmpty) return false;
    return true;
  }
}
