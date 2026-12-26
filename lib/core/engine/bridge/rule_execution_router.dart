import 'rule_capability_classifier.dart';

/// 规则执行引擎选择结果（统一由 QuickJS 主引擎执行，按需启用纯 Java/Rhino 增强通道）。
enum SelectedRuleEngine {
  /// 跨端通用 QuickJS + 原生垫片（可叠加 Java/Rhino 增强）。
  quickJsWithShims,
}

/// 跨端规则执行路由器：
/// 结合 `RuleCapabilityClassifier` 静态能力标签决定是否为当前规则启用 `nativeJavaCompatibility`
/// （Android 走 `JavaReflectionSession` + `RhinoJavaEnhancer`，PC 走 `PcJavaReflectHost`）。
class RuleExecutionRouter {
  RuleExecutionRouter._();

  static final Map<String, RuleCapabilityReport> _reportCache = {};

  static void clearCache() => _reportCache.clear();

  /// 对规则脚本做静态分类并缓存（按 [cacheKey] 复用，避免重复扫描）。
  static RuleCapabilityReport classifyCached(String cacheKey, String source) {
    if (cacheKey.isEmpty) return RuleCapabilityClassifier.classify(source);
    return _reportCache.putIfAbsent(
      cacheKey,
      () => RuleCapabilityClassifier.classify(source),
    );
  }

  /// 规则执行统一走 QuickJS 主引擎。
  static Future<SelectedRuleEngine> selectEngine({
    required String source,
    String cacheKey = '',
    bool preferNativeRhinoOnAndroid = false,
    bool? isAndroidOverride,
  }) async {
    classifyCached(cacheKey, source);
    return SelectedRuleEngine.quickJsWithShims;
  }
}
