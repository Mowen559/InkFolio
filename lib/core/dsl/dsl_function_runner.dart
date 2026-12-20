import 'dart:async';
import 'package:dio/dio.dart';
import 'dsl_isolated_script.dart';
import 'dsl_contract_guard.dart';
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
    CancelToken? cancelToken,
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
      result = await DslIsolatedScript.execute(
        code,
        paramsMap,
        inputData,
        timeoutMs: (step['timeoutMs'] as num?)?.toInt() ?? 3000,
        cancelToken: cancelToken,
        maxBudgetBytes: 8 * 1024 * 1024,
      );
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

  static List<String> validateOutputContract(dynamic data, String expectContract) =>
      DslContractGuard.output(data, expectContract);
}
