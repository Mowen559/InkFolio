import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import '../../domain/models/rule.dart';
import '../config/hiker_java_policy.dart';
import 'bridge/hiker_java_resources.dart';
import 'bridge/pc_jvm_reflect_bridge.dart';
import 'bridge/rule_execution_router.dart';

/// 规则执行引擎与 Java/Rhino 增强探针：
/// 全部规则统一由 QuickJS 主引擎执行；结合 `RuleExecutionRouter` 静态分类与用户策略
/// 决定是否为当前会话开启 `nativeJavaCompatibility`（纯 Java `RhinoJavaEnhancer` + 反射加速）。
class HikerRunnerEngineProbe {
  HikerRunnerEngineProbe._();

  static final RegExp _localRequirePattern = RegExp(
    r'''hiker://files/([^"'`\s\)\?]+)''',
  );
  static const int _maxLocalModules = 4;
  static const int _maxModuleScanBytes = 256 * 1024;
  static bool? _cachedLocalPcJvm;

  @visibleForTesting
  static void resetPcJvmCacheForTesting() => _cachedLocalPcJvm = null;

  static Future<bool> hasLocalPcJvm({
    Future<bool> Function()? pcJvmAvailableOverride,
  }) async {
    if (pcJvmAvailableOverride != null) return pcJvmAvailableOverride();
    if (_cachedLocalPcJvm != null) return _cachedLocalPcJvm!;
    if (PcJvmReflectBridge.hasActiveSession) return _cachedLocalPcJvm = true;
    if (!PcJvmReflectBridge.isDesktopSupported) return _cachedLocalPcJvm = false;
    try {
      final home = await HikerJavaResources.javaHome();
      return _cachedLocalPcJvm = (home != null && home.trim().isNotEmpty);
    } catch (_) {
      return _cachedLocalPcJvm = false;
    }
  }

  static String collectRuleSource(
    HikerRule rule, {
    String? filesDirectory,
  }) {
    final buf = StringBuffer();
    for (final part in [
      rule.preRule,
      rule.findRule,
      rule.detailFindRule,
      rule.sdetailFindRule,
      rule.searchFind,
      rule.pages,
    ]) {
      if (part != null && part.isNotEmpty) {
        buf.writeln(part);
      }
    }
    final rootDir = filesDirectory?.trim();
    if (rootDir != null && rootDir.isNotEmpty) {
      _appendReferencedLocalModules(buf, buf.toString(), rootDir);
    }
    return buf.toString();
  }

  static void _appendReferencedLocalModules(
    StringBuffer buf,
    String seedSource,
    String filesDirectory,
  ) {
    final seen = <String>{};
    for (final match in _localRequirePattern.allMatches(seedSource)) {
      if (seen.length >= _maxLocalModules) break;
      final rel = match.group(1)?.trim();
      if (rel == null || rel.isEmpty || rel.contains('..')) continue;
      if (!seen.add(rel)) continue;
      try {
        final file = File(path.join(filesDirectory, rel));
        if (!file.existsSync()) continue;
        final stat = file.statSync();
        if (stat.size <= 0 || stat.size > _maxModuleScanBytes) continue;
        buf.writeln(file.readAsStringSync());
      } catch (_) {}
    }
  }

  /// 解析当前页面会话是否启用原生 Java / Rhino 增强（仅增强 Java 通道，不再分流整条规则离开发动机 QuickJS）。
  static Future<bool> resolveJavaEnhanced(
    HikerRule rule, {
    String? filesDirectory,
    bool? isAndroidOverride,
    Future<bool> Function()? pcJvmAvailableOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final perRuleMode = await HikerJavaPolicy.getRuleRhinoOverride(rule.title);
    await HikerJavaPolicy.loadRhinoMode();
    final effectiveMode = perRuleMode ?? HikerJavaPolicy.rhinoMode;
    if (effectiveMode == HikerAndroidRhinoMode.disableRhino) {
      rule.nativeJavaCompatibility = false;
      return false;
    }
    if (effectiveMode == HikerAndroidRhinoMode.forceRhino) {
      rule.nativeJavaCompatibility = true;
      return true;
    }

    final explicitRuleFlag = rule.nativeJavaCompatibility;
    if (explicitRuleFlag == false) return false;
    await HikerJavaPolicy.load();
    if (explicitRuleFlag == true || HikerJavaPolicy.enabled) return true;

    final source = collectRuleSource(rule, filesDirectory: filesDirectory);
    final cacheKey = '${rule.id}:${rule.version}:${source.length}';
    final report = RuleExecutionRouter.classifyCached(cacheKey, source);
    final autoEnable = report.prefersNativeRhino &&
        (isAndroid || await hasLocalPcJvm(pcJvmAvailableOverride: pcJvmAvailableOverride));
    if (autoEnable) {
      rule.nativeJavaCompatibility = true;
    }
    debugPrint(
      '[EngineRouter][${rule.title}] engine=quickJsWithShims mode=${effectiveMode.wireValue} '
      'tier=${report.tier.name} x5=${report.needsX5WebView} javaEnhanced=$autoEnable '
      'srcLen=${source.length} features=${report.matchedFeatures.join(",")}',
    );
    return autoEnable;
  }
}
