import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/rule_health_checker.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('RuleHealthChecker 回归测试', () {
    test('checkSingle 自动跳过 rule_interface 与无首页脚本规则', () async {
      final iface = HikerRule(
        id: 'r_iface',
        title: '依赖接口',
        url: 'hiker://empty',
        type: 'rule_interface',
        findRule: 'js:setResult([]);',
      );
      final noScript = HikerRule(
        id: 'r_empty_script',
        title: '空脚本规则',
        url: 'hiker://empty',
        findRule: '',
      );

      final r1 = await RuleHealthChecker.checkSingle(iface);
      final r2 = await RuleHealthChecker.checkSingle(noScript);

      expect(r1.status, equals(RuleHealthStatus.skipped));
      expect(r1.isFailed, isFalse);
      expect(r2.status, equals(RuleHealthStatus.skipped));
    });

    test('checkBatch 支持 4 路并发进度回调与取消令牌', () async {
      final rules = List.generate(
        6,
        (i) => HikerRule(id: 'r_$i', title: 'Rule $i', url: 'hiker://empty', findRule: 'js:setResult([]);'),
      );
      final token = RuleHealthCancelToken();
      var progressCalls = 0;

      final results = await RuleHealthChecker.checkBatch(
        rules,
        concurrency: 2,
        cancelToken: token,
        onProgress: (res, completed, total) {
          progressCalls++;
          if (completed >= 2) token.cancel();
        },
        probeOverride: (rule) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return RuleHealthResult(
            rule: rule,
            status: rule.id == 'r_0' ? RuleHealthStatus.healthy : RuleHealthStatus.empty,
            itemCount: rule.id == 'r_0' ? 5 : 0,
            latencyMs: 10,
          );
        },
      );

      expect(progressCalls, greaterThanOrEqualTo(2));
      expect(results.length, lessThanOrEqualTo(4));
      expect(results.any((r) => r.status == RuleHealthStatus.healthy), isTrue);
      expect(results.any((r) => r.isFailed), isTrue);
    });
  });
}
