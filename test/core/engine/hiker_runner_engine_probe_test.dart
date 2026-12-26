import 'package:deepcloud_mobile/core/config/hiker_java_policy.dart';
import 'package:deepcloud_mobile/core/engine/bridge/rule_execution_router.dart';
import 'package:deepcloud_mobile/core/engine/hiker_runner_engine_probe.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    RuleExecutionRouter.clearCache();
    HikerJavaPolicy.enabled = false;
    HikerJavaPolicy.resetRhinoStateForTesting();
    HikerJavaPolicy.debugKvReader = (_) async => null;
    HikerJavaPolicy.debugKvWriter = (_, __) async {};
  });

  tearDown(() {
    HikerJavaPolicy.resetRhinoStateForTesting();
    HikerJavaPolicy.debugKvReader = null;
    HikerJavaPolicy.debugKvWriter = null;
  });

  test('auto mode keeps native Java disabled by default for Java/Synchronizer rules on Android', () async {
    await HikerJavaPolicy.saveRhinoMode(HikerAndroidRhinoMode.auto);
    final rule = HikerRule(
      id: 'r_java',
      title: 'Java Test Rule',
      url: 'https://example.com',
      findRule: 'js: var c = javax.crypto.Cipher.getInstance("AES/CTR/NoPadding");',
    );
    final enabled = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      rule,
      isAndroidOverride: true,
    );
    expect(enabled, isFalse);
    expect(rule.nativeJavaCompatibility, isNull);
  });

  test('keeps native Java disabled for pure JS rules on Android', () async {
    final rule = HikerRule(
      id: 'r_js',
      title: 'Pure JS Rule',
      url: 'https://example.com',
      findRule: 'js: var list = pdfa(getResCode(), ".item"); setResult(list);',
    );
    final enabled = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      rule,
      isAndroidOverride: true,
    );
    expect(enabled, isFalse);
  });

  test('respects explicit false on rule.nativeJavaCompatibility', () async {
    final rule = HikerRule(
      id: 'r_off',
      title: 'Opt-out Rule',
      url: 'https://example.com',
      nativeJavaCompatibility: false,
      findRule: 'js: var b = new java.math.BigInteger("1");',
    );
    final enabled = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      rule,
      isAndroidOverride: true,
    );
    expect(enabled, isFalse);
  });

  test('default Rhino policy is disableRhino (OFF by default)', () async {
    expect(HikerAndroidRhinoMode.fromWire(null), HikerAndroidRhinoMode.disableRhino);
    expect(HikerAndroidRhinoMode.fromWire('unknown'), HikerAndroidRhinoMode.disableRhino);
    expect(HikerJavaPolicy.rhinoMode, HikerAndroidRhinoMode.disableRhino);
    expect(await HikerJavaPolicy.isNativeRhinoDisabledFor('Any Rule'), isTrue);
  });

  test('global disableRhino mode blocks Rhino even for Java-heavy rules', () async {
    await HikerJavaPolicy.saveRhinoMode(HikerAndroidRhinoMode.disableRhino);
    final javaRule = HikerRule(
      id: 'r_disabled',
      title: 'Java Heavy Disabled',
      url: 'https://example.com',
      findRule: 'js: var c = javax.crypto.Cipher.getInstance("AES/CTR/NoPadding");',
    );
    final enabled = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      javaRule,
      isAndroidOverride: true,
    );
    expect(enabled, isFalse);
    expect(await HikerJavaPolicy.isNativeRhinoDisabledFor(javaRule.title), isTrue);
  });

  test('global forceRhino mode routes pure JS rules to Rhino on Android', () async {
    await HikerJavaPolicy.saveRhinoMode(HikerAndroidRhinoMode.forceRhino);
    final jsRule = HikerRule(
      id: 'r_forced',
      title: 'Pure JS Forced',
      url: 'https://example.com',
      findRule: 'js: setResult([{title:"ok"}]);',
    );
    final enabled = await HikerRunnerEngineProbe.resolveJavaEnhanced(
      jsRule,
      isAndroidOverride: true,
    );
    expect(enabled, isTrue);
  });

  test('per-rule override takes precedence over global Rhino policy', () async {
    await HikerJavaPolicy.saveRhinoMode(HikerAndroidRhinoMode.disableRhino);
    final rule = HikerRule(
      id: 'r_override',
      title: 'Override Rule',
      url: 'https://example.com',
      findRule: 'js: setResult([{title:"ok"}]);',
    );
    await HikerJavaPolicy.saveRuleRhinoOverride(rule.title, HikerAndroidRhinoMode.forceRhino);
    expect(
      await HikerRunnerEngineProbe.resolveJavaEnhanced(rule, isAndroidOverride: true),
      isTrue,
    );

    await HikerJavaPolicy.saveRhinoMode(HikerAndroidRhinoMode.forceRhino);
    await HikerJavaPolicy.saveRuleRhinoOverride(rule.title, HikerAndroidRhinoMode.disableRhino);
    rule.nativeJavaCompatibility = null;
    expect(
      await HikerRunnerEngineProbe.resolveJavaEnhanced(rule, isAndroidOverride: true),
      isFalse,
    );
  });

  test('auto mode keeps PC enhancement disabled even when local JVM is available', () async {
    final javaRule = HikerRule(
      id: 'r_pc_java',
      title: 'PC Java Rule',
      url: 'https://example.com',
      findRule: 'js: var b = new java.math.BigInteger("1");',
    );
    expect(
      await HikerRunnerEngineProbe.resolveJavaEnhanced(
        javaRule,
        isAndroidOverride: false,
        pcJvmAvailableOverride: () async => true,
      ),
      isFalse,
    );
    javaRule.nativeJavaCompatibility = null;
    expect(
      await HikerRunnerEngineProbe.resolveJavaEnhanced(
        javaRule,
        isAndroidOverride: false,
        pcJvmAvailableOverride: () async => false,
      ),
      isFalse,
    );
  });
}
