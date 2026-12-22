/// 规则运行时能力标签（用于按平台自动路由至 Android 原生 Rhino 或 QuickJS/垫片）。
enum RuleCapabilityTier {
  /// 纯 JavaScript / DOM / HTTP，无 Java 或 Android 反射依赖。
  pureJs,

  /// 仅使用标准 Java 工具类（Cipher / BigInteger / Base64 / MessageDigest / URL / File）。
  javaStdlib,

  /// 依赖完整 Java 反射、Synchronizer、DexClassLoader 或 Android SDK。
  javaReflectFull,
}

/// 静态规则能力分类结果。
class RuleCapabilityReport {
  const RuleCapabilityReport({
    required this.tier,
    required this.needsX5WebView,
    required this.matchedFeatures,
  });

  final RuleCapabilityTier tier;
  final bool needsX5WebView;
  final Set<String> matchedFeatures;

  bool get prefersNativeRhino => tier != RuleCapabilityTier.pureJs;
}

/// 轻量零依赖规则静态特征分类器（导入或首次加载时扫描一次，运行时可直接缓存结果）。
class RuleCapabilityClassifier {
  RuleCapabilityClassifier._();

  static final RegExp _x5Pattern = RegExp(
    r'\b(x5_webview_single|fba\s*\.)',
    multiLine: true,
  );

  static final List<(String, RegExp)> _reflectPatterns = [
    ('Synchronizer', RegExp(r'\bSynchronizer\b')),
    ('java.lang.reflect', RegExp(r'\bjava\.lang\.reflect\b')),
    ('DexClassLoader', RegExp(r'\bDexClassLoader\b')),
    ('JavaAdapter', RegExp(r'\bJavaAdapter\b')),
    ('android.*', RegExp(r'\b(?:Packages\.)?android\.[a-zA-Z]')),
    ('importClass', RegExp(r'\b(importClass|importPackage)\s*\(')),
  ];

  static final List<(String, RegExp)> _stdlibPatterns = [
    ('javax.crypto', RegExp(r'\b(?:Packages\.)?javax\.crypto\b')),
    ('java.math.BigInteger', RegExp(r'\b(?:Packages\.)?java\.math\.BigInteger\b')),
    ('java.security', RegExp(r'\b(?:Packages\.)?java\.security\b')),
    ('java.net', RegExp(r'\b(?:Packages\.)?java\.net\b')),
    ('java.io', RegExp(r'\b(?:Packages\.)?java\.io\b')),
    ('java.nio', RegExp(r'\b(?:Packages\.)?java\.nio\b')),
    ('java.util.Base64', RegExp(r'\b(?:Packages\.)?java\.util\.Base64\b')),
    ('Packages.java', RegExp(r'\bPackages\.java\.[a-zA-Z]')),
  ];

  static RuleCapabilityReport classify(String source) {
    if (source.isEmpty) {
      return const RuleCapabilityReport(
        tier: RuleCapabilityTier.pureJs,
        needsX5WebView: false,
        matchedFeatures: {},
      );
    }
    final features = <String>{};
    final needsX5 = _x5Pattern.hasMatch(source);
    if (needsX5) features.add('x5_webview');

    var hasReflect = false;
    for (final (name, pattern) in _reflectPatterns) {
      if (pattern.hasMatch(source)) {
        hasReflect = true;
        features.add(name);
      }
    }

    var hasStdlib = false;
    for (final (name, pattern) in _stdlibPatterns) {
      if (pattern.hasMatch(source)) {
        hasStdlib = true;
        features.add(name);
      }
    }

    final tier = hasReflect
        ? RuleCapabilityTier.javaReflectFull
        : hasStdlib
            ? RuleCapabilityTier.javaStdlib
            : RuleCapabilityTier.pureJs;

    return RuleCapabilityReport(
      tier: tier,
      needsX5WebView: needsX5,
      matchedFeatures: Set.unmodifiable(features),
    );
  }
}
