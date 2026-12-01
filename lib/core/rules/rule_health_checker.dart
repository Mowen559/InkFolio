import 'dart:async';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../../domain/models/rule.dart';

/// 单条规则测活状态
enum RuleHealthStatus { healthy, empty, timeout, error, skipped }

/// 单条规则测活结果
class RuleHealthResult {
  final HikerRule rule;
  final RuleHealthStatus status;
  final int itemCount;
  final int latencyMs;
  final String message;

  const RuleHealthResult({
    required this.rule,
    required this.status,
    this.itemCount = 0,
    this.latencyMs = 0,
    this.message = '',
  });

  bool get isFailed =>
      status == RuleHealthStatus.empty ||
      status == RuleHealthStatus.timeout ||
      status == RuleHealthStatus.error;
}

/// 批量测活取消令牌
class RuleHealthCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// 规则单条探针执行器签名（便于测试注入）
typedef RuleHealthProbeFn = Future<RuleHealthResult> Function(HikerRule rule);

/// 宿主级规则批量测活与失效检测服务
///
/// 采用按需单条水合（避免全量加载 OOM）+ 隔离作用域并发探针（默认 4 路）+ 超时熔断。
class RuleHealthChecker {
  RuleHealthChecker._();

  static const Duration defaultTimeout = Duration(seconds: 8);

  /// 检测单条规则的首页可用性
  static Future<RuleHealthResult> checkSingle(
    HikerRule rawRule, {
    Duration timeout = defaultTimeout,
  }) async {
    final sw = Stopwatch()..start();
    try {
      // 按需从数据库水合完整脚本字段
      final rule = (rawRule.findRule == null && rawRule.sourceJson == null && rawRule.pages == null)
          ? (await AppDatabase.instance.getRuleById(rawRule.id)) ?? rawRule
          : rawRule;

      final typeLower = (rule.type ?? '').toLowerCase();
      if (typeLower == 'rule_interface' || typeLower == 'sub_rule') {
        return RuleHealthResult(
          rule: rule,
          status: RuleHealthStatus.skipped,
          latencyMs: sw.elapsedMilliseconds,
          message: '依赖/子规则无需单独测活',
        );
      }

      if (rule.isDeepApp) {
        return RuleHealthResult(
          rule: rule,
          status: RuleHealthStatus.skipped,
          latencyMs: sw.elapsedMilliseconds,
          message: '微应用由独立运行时管理',
        );
      }

      final hasFindRule = (rule.findRule ?? '').trim().isNotEmpty;
      if (!hasFindRule) {
        return RuleHealthResult(
          rule: rule,
          status: RuleHealthStatus.skipped,
          latencyMs: sw.elapsedMilliseconds,
          message: '无首页解析脚本',
        );
      }

      final runner = HikerIsolateRunner(
        rule: rule,
        timeout: timeout,
        poolable: false,
        poolScope: 'health_check',
      );
      try {
        await runner.initSandbox(currentUrl: rule.url, page: 1).timeout(timeout);
        final items = await runner.executeHome().timeout(timeout);
        sw.stop();
        if (items.isNotEmpty) {
          return RuleHealthResult(
            rule: rule,
            status: RuleHealthStatus.healthy,
            itemCount: items.length,
            latencyMs: sw.elapsedMilliseconds,
            message: '正常 (${items.length} 条)',
          );
        }
        return RuleHealthResult(
          rule: rule,
          status: RuleHealthStatus.empty,
          itemCount: 0,
          latencyMs: sw.elapsedMilliseconds,
          message: '返回空列表（可能站点改版/需登录/风控）',
        );
      } finally {
        runner.dispose();
      }
    } on TimeoutException {
      sw.stop();
      return RuleHealthResult(
        rule: rawRule,
        status: RuleHealthStatus.timeout,
        latencyMs: sw.elapsedMilliseconds,
        message: '请求或执行超时 (>${timeout.inSeconds}s)',
      );
    } catch (e) {
      sw.stop();
      final msg = e.toString().replaceAll(RegExp(r'^Exception:\s*'), '');
      final isTimeout = msg.toLowerCase().contains('timeout') || msg.contains('超时');
      return RuleHealthResult(
        rule: rawRule,
        status: isTimeout ? RuleHealthStatus.timeout : RuleHealthStatus.error,
        latencyMs: sw.elapsedMilliseconds,
        message: msg.length > 90 ? '${msg.substring(0, 90)}...' : msg,
      );
    }
  }

  /// 并发批量测活（默认 4 路并发），流式回传每条结果
  static Future<List<RuleHealthResult>> checkBatch(
    List<HikerRule> rules, {
    int concurrency = 4,
    Duration timeout = defaultTimeout,
    RuleHealthCancelToken? cancelToken,
    void Function(RuleHealthResult result, int completed, int total)? onProgress,
    RuleHealthProbeFn? probeOverride,
  }) async {
    if (rules.isEmpty) return const [];
    final results = List<RuleHealthResult?>.filled(rules.length, null);
    var nextIndex = 0;
    var completed = 0;
    final workerCount = concurrency.clamp(1, rules.length);
    final probe = probeOverride ?? ((HikerRule r) => checkSingle(r, timeout: timeout));

    Future<void> worker() async {
      while (true) {
        if (cancelToken?.isCancelled == true) return;
        final idx = nextIndex++;
        if (idx >= rules.length) return;
        final res = await probe(rules[idx]);
        if (cancelToken?.isCancelled == true) return;
        results[idx] = res;
        completed++;
        onProgress?.call(res, completed, rules.length);
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results.whereType<RuleHealthResult>().toList();
  }
}
