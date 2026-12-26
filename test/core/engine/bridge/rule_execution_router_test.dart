import 'package:deepcloud_mobile/core/engine/bridge/rule_execution_router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(RuleExecutionRouter.clearCache);

  test('routes all rules to single unified QuickJS runtime with classification caching', () async {
    final pure = await RuleExecutionRouter.selectEngine(
      source: 'var list = pdfa(html, ".item");',
      cacheKey: 'pure-1',
      isAndroidOverride: true,
    );
    expect(pure, SelectedRuleEngine.quickJsWithShims);

    final javaRule = await RuleExecutionRouter.selectEngine(
      source: 'var s = new Packages.org.mozilla.javascript.Synchronizer(fn);',
      cacheKey: 'java-1',
      isAndroidOverride: true,
    );
    expect(javaRule, SelectedRuleEngine.quickJsWithShims);
    expect(RuleExecutionRouter.classifyCached('java-1', '').prefersNativeRhino, isTrue);

    final desktop = await RuleExecutionRouter.selectEngine(
      source: 'var c = javax.crypto.Cipher.getInstance("AES/CTR/NoPadding");',
      cacheKey: 'java-2',
      isAndroidOverride: false,
    );
    expect(desktop, SelectedRuleEngine.quickJsWithShims);
  });
}
