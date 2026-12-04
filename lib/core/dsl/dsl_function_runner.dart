import 'dart:async';
import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'dsl_expression_and_extractors.dart';

typedef DslCustomFunctionRunner = FutureOr<dynamic> Function(
  String fnName,
  String code,
  Map<String, dynamic> params,
  dynamic input,
);

/// DeepApp v1 受控纯逻辑函数沙箱执行器（对应 `functions` + `op: "callFunction"`）
class DslFunctionRunner {
  DslFunctionRunner._();

  static const Map<String, List<String>> outputContracts = {
    'MediaItem': ['id', 'title'],
    'CategoryItem': ['label', 'value'],
    'DetailPayload': ['title', 'playlists'],
    'PlayResult': ['url'],
    'ShareLink': ['provider', 'url'],
    'ShareEntry': ['id', 'name', 'isDir'],
  };

  static Future<dynamic> execute({
    required DeepAppPackage pkg,
    required Map<String, dynamic> step,
    required Map<String, dynamic> stepCtx,
    required dynamic inputData,
    DslCustomFunctionRunner? customRunner,
  }) async {
    final fnName = '${step['fn'] ?? ''}'.trim();
    final fnDef = pkg.functions[fnName];
    final code = fnDef?['code']?.toString() ?? '';
    if (fnDef == null || code.trim().isEmpty) {
      throw StateError('未找到受控逻辑函数 "$fnName"');
    }

    final rawParams = step['params'] ?? stepCtx['params'] ?? const <String, dynamic>{};
    final evalParams = DslExpressionAndExtractors.evaluate(rawParams, stepCtx);
    final paramsMap = evalParams is Map ? Map<String, dynamic>.from(evalParams) : <String, dynamic>{};

    final dynamic result;
    if (customRunner != null) {
      result = await customRunner(fnName, code, paramsMap, inputData);
    } else {
      result = _runInQuickJs(fnName, code, paramsMap, inputData);
    }

    final expectContract = '${step['returns'] ?? fnDef['returns'] ?? ''}'.trim();
    if (expectContract.isNotEmpty) {
      final errors = validateOutputContract(result, expectContract);
      if (errors.isNotEmpty) {
        throw FormatException('函数 "$fnName" 输出不符合契约 $expectContract: ${errors.first}');
      }
    }
    return result;
  }

  static dynamic _runInQuickJs(
    String fnName,
    String code,
    Map<String, dynamic> params,
    dynamic inputData,
  ) {
    final runtime = getJavascriptRuntime();
    try {
      final paramsJson = jsonEncode(params);
      final inputJson = jsonEncode(inputData);
      final script = '''
(function() {
  "use strict";
  var params = $paramsJson;
  var input = $inputJson;
  try {
    var out = (function(params, input) {
      $code
    })(params, input);
    return JSON.stringify({ __ok: true, value: out === undefined ? null : out });
  } catch (err) {
    return JSON.stringify({ __ok: false, error: String(err && err.message ? err.message : err) });
  }
})();
''';
      final res = runtime.evaluate(script);
      final rawStr = res.stringResult.trim();
      if (res.isError) {
        throw StateError('函数 "$fnName" 执行异常: $rawStr');
      }
      final decoded = jsonDecode(rawStr);
      if (decoded is Map) {
        if (decoded['__ok'] != true) {
          throw StateError('函数 "$fnName" 执行异常: ${decoded['error'] ?? 'unknown'}');
        }
        return decoded['value'];
      }
      return decoded;
    } finally {
      runtime.dispose();
    }
  }

  static List<String> validateOutputContract(dynamic data, String expectContract) {
    final clean = expectContract.trim();
    if (clean.isEmpty) return const [];
    final isArray = clean.endsWith('[]');
    final baseName = isArray ? clean.substring(0, clean.length - 2) : clean;
    final requiredKeys = outputContracts[baseName];
    if (requiredKeys == null) return ['未知的输出契约 "$clean"'];

    final errors = <String>[];
    if (isArray) {
      if (data is! List) return ['期望返回 $clean 数组，实际为 ${data.runtimeType}'];
      final limit = data.length < 20 ? data.length : 20;
      for (var i = 0; i < limit; i++) {
        final item = data[i];
        if (item is! Map) {
          errors.add('第 $i 项不是对象');
          continue;
        }
        for (final key in requiredKeys) {
          final v = item[key];
          if (v == null || v.toString().trim().isEmpty) {
            errors.add('第 $i 项缺少必填字段 "$key"');
          }
        }
      }
      return errors;
    }

    if (data is! Map) return ['期望返回 $clean 对象，实际为 ${data.runtimeType}'];
    for (final key in requiredKeys) {
      if (data[key] == null) {
        errors.add('返回对象缺少必填字段 "$key"');
      }
    }
    return errors;
  }
}
