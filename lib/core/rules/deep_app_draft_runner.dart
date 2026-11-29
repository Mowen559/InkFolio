import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/hiker_debug_console.dart';
import 'deep_app_rule_validator.dart';

/// 墨海原生 DeepApp 无状态管道试跑执行器函数签名
typedef DeepAppPipelineSandboxExecutor = Future<DslPipelineOutcome> Function({
  required DeepAppPackage pkg,
  required String pipelineName,
  required Map<String, dynamic> context,
});

/// 墨海原生 DeepPage DSL v1 无状态管道试跑器（复用 DslIsolateExecutor，零写库）
class DeepAppDraftRunner {
  DeepAppDraftRunner._();

  static bool isDeepAppPayload(Map<String, dynamic>? input) {
    if (input == null) return false;
    return input['kind'] == 'DeepApp' || input['schemaVersion'] == '1.0';
  }

  static Future<Map<String, dynamic>> runDraftPipeline({
    required Map<String, dynamic> packageJson,
    String? pipelineName,
    Map<String, dynamic>? state,
    Map<String, dynamic>? env,
    Map<String, dynamic>? params,
    Map<String, dynamic>? route,
    DeepAppPipelineSandboxExecutor? sandboxExecutor,
  }) async {
    final watch = Stopwatch()..start();
    final validation = DeepAppRuleValidator.validatePackageMap(packageJson);
    if (!validation.valid) {
      watch.stop();
      return {
        'success': false,
        'ruleKind': 'deep_app',
        'durationMs': watch.elapsedMilliseconds,
        'error': validation.errors.first.message,
        'validation': validation.toJson(),
      };
    }

    final pkg = DeepAppPackage.fromJson(packageJson);
    final chosenPipeline = (pipelineName?.trim().isNotEmpty ?? false)
        ? pipelineName!.trim()
        : (pkg.pipelines.containsKey('fetchHome')
            ? 'fetchHome'
            : (pkg.pipelines.keys.isNotEmpty ? pkg.pipelines.keys.first : ''));
    if (chosenPipeline.isEmpty || !pkg.pipelines.containsKey(chosenPipeline)) {
      watch.stop();
      return {
        'success': false,
        'ruleKind': 'deep_app',
        'durationMs': watch.elapsedMilliseconds,
        'availablePipelines': pkg.pipelines.keys.toList(),
        'error': '未找到可试跑的 DeepApp 数据管道: $chosenPipeline',
      };
    }

    final entryState = pkg.pages[pkg.entryPage]?.state ?? const <String, dynamic>{};
    final execContext = <String, dynamic>{
      'state': {...entryState, if (state != null) ...state},
      'params': params ?? const <String, dynamic>{},
      'env': env ?? const <String, dynamic>{},
      'route': route ?? const <String, dynamic>{},
    };

    try {
      final outcome = sandboxExecutor != null
          ? await sandboxExecutor(pkg: pkg, pipelineName: chosenPipeline, context: execContext)
          : await DslIsolateExecutor().execute(pkg, chosenPipeline, execContext, bypassCache: true);
      watch.stop();
      final itemCount = outcome.data is List ? (outcome.data as List).length : 1;
      HikerDebugConsole.instance.record(
        ruleTitle: pkg.name,
        message: 'DeepApp 管道 "$chosenPipeline" 试跑完成，耗时 ${watch.elapsedMilliseconds}ms',
      );
      return {
        'success': true,
        'ruleKind': 'deep_app',
        'appId': pkg.id,
        'appName': pkg.name,
        'pipeline': chosenPipeline,
        'availablePipelines': pkg.pipelines.keys.toList(),
        'durationMs': watch.elapsedMilliseconds,
        'fromCache': outcome.fromCache,
        'itemCount': itemCount,
        'data': outcome.data,
        'warnings': validation.warnings.map((w) => w.toJson()).toList(),
      };
    } catch (e) {
      watch.stop();
      HikerDebugConsole.instance.record(
        ruleTitle: pkg.name,
        level: 'error',
        message: 'DeepApp 管道 "$chosenPipeline" 试跑异常: $e',
      );
      return {
        'success': false,
        'ruleKind': 'deep_app',
        'appId': pkg.id,
        'pipeline': chosenPipeline,
        'durationMs': watch.elapsedMilliseconds,
        'error': e.toString(),
      };
    }
  }

  /// 将通过校验的 DeepApp JSON 包封装为客户端规则库标准 [HikerRule] 壳实体
  static HikerRule wrapAsHostRule(
    Map<String, dynamic> packageJson, {
    String? existingId,
    String? group,
    String? encodedSourceJson,
  }) {
    final pkg = DeepAppPackage.fromJson(packageJson);
    final appMeta = packageJson['app'] is Map ? Map<String, dynamic>.from(packageJson['app'] as Map) : const {};
    final resolvedTitle = pkg.name.trim().isEmpty ? pkg.id : pkg.name.trim();
    final resolvedGroup = (group ?? packageJson['group']?.toString() ?? '默认').trim();
    final id = (existingId != null && existingId.trim().isNotEmpty)
        ? existingId.trim()
        : HikerRule.generateStableId(resolvedTitle);

    return HikerRule(
      id: id,
      title: resolvedTitle,
      author: appMeta['author']?.toString() ?? '',
      version: pkg.version.toString(),
      url: 'deepapp://${pkg.id}',
      colType: 'movie_3',
      type: 'deep_app',
      group: resolvedGroup.isEmpty ? '默认' : resolvedGroup,
      icon: appMeta['icon']?.toString(),
      sourceJson: encodedSourceJson,
    );
  }
}
