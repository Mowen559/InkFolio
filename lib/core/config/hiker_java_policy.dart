import 'dart:convert';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';

/// Android 原生 Rhino 执行策略。
enum HikerAndroidRhinoMode {
  /// 智能按需：仅命中 Java / 反射 / Synchronizer 特征时启用原生 Rhino，纯 JS 走 QuickJS。
  auto('auto', '智能按需', '仅含 Java / 反射调用的规则启用原生 Rhino，纯 JS 走 QuickJS'),

  /// 强制原生 Rhino：Android 上所有 JS 规则均优先经 Rhino 执行（失败自动回退 QuickJS）。
  forceRhino('forceRhino', '强制原生 Rhino', 'Android 上所有 JS 规则均优先走原生 Rhino'),

  /// 纯 QuickJS 垫片（默认关闭原生 Rhino）：完全禁用原生 Rhino，所有规则仅走 QuickJS + 垫片。
  disableRhino('disableRhino', '纯 QuickJS 垫片（默认）', '默认关闭原生 Rhino，所有规则仅走 QuickJS + 垫片');

  const HikerAndroidRhinoMode(this.wireValue, this.label, this.description);
  final String wireValue;
  final String label;
  final String description;

  static HikerAndroidRhinoMode fromWire(String? raw) {
    final normalized = raw?.trim();
    for (final mode in values) {
      if (mode.wireValue == normalized) return mode;
    }
    return HikerAndroidRhinoMode.disableRhino;
  }
}

/// Local Hiker preference. Not part of exported rule data or TVBox policy.
class HikerJavaPolicy {
  static const key = '__hiker_native_java_compatibility__';
  static const rhinoModeKey = '__hiker_android_rhino_mode__';
  static const ruleRhinoModePrefix = '__hiker_rule_rhino_mode__:';

  static bool enabled = false;
  static HikerAndroidRhinoMode rhinoMode = HikerAndroidRhinoMode.disableRhino;
  static final Map<String, HikerAndroidRhinoMode> _ruleRhinoOverrides = {};

  static bool _loaded = false;
  static bool _rhinoModeLoaded = false;
  static Future<void>? _loading;
  static Future<HikerAndroidRhinoMode>? _loadingRhinoMode;
  static Future<String?> Function()? debugReader;
  static Future<void> Function(String)? debugWriter;
  static Future<String?> Function(String storageKey)? debugKvReader;
  static Future<void> Function(String storageKey, String value)? debugKvWriter;

  static String _ruleKey(String ruleTitle) => '$ruleRhinoModePrefix${ruleTitle.trim()}';

  static Future<String?> _readKv(String storageKey) async {
    if (debugKvReader != null) return debugKvReader!(storageKey);
    if (debugReader != null || debugWriter != null) return null;
    if (!AppDatabase.instance.isDatabaseOpen) return null;
    try {
      return await AppDatabase.instance.getVar(storageKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeKv(String storageKey, String value) async {
    if (debugKvWriter != null) {
      await debugKvWriter!(storageKey, value);
      return;
    }
    if (!AppDatabase.instance.isDatabaseOpen) return;
    try {
      if (value.isEmpty) {
        await AppDatabase.instance.clearVar(storageKey);
      } else {
        await AppDatabase.instance.putVar(storageKey, value);
      }
    } catch (_) {}
  }

  static Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final raw = await (debugReader?.call() ?? _readKv(key));
        enabled = jsonDecode(raw ?? 'false') == true;
      } catch (_) {
        enabled = false;
      }
      _loaded = true;
      _loading = null;
    }();
  }

  static Future<void> save(bool value) async {
    final writer = debugWriter;
    if (writer != null) {
      await writer(jsonEncode(value));
    } else {
      await AppDatabase.instance.putVar(key, jsonEncode(value));
    }
    enabled = value;
    _loaded = true;
    _loading = null;
  }

  static Future<HikerAndroidRhinoMode> loadRhinoMode() {
    if (_rhinoModeLoaded) return Future<HikerAndroidRhinoMode>.value(rhinoMode);
    if (debugKvReader == null && !AppDatabase.instance.isDatabaseOpen) {
      _rhinoModeLoaded = true;
      return Future<HikerAndroidRhinoMode>.value(rhinoMode);
    }
    return _loadingRhinoMode ??= () async {
      final raw = await _readKv(rhinoModeKey);
      rhinoMode = HikerAndroidRhinoMode.fromWire(raw);
      _rhinoModeLoaded = true;
      _loadingRhinoMode = null;
      return rhinoMode;
    }();
  }

  static Future<void> saveRhinoMode(HikerAndroidRhinoMode mode) async {
    rhinoMode = mode;
    _rhinoModeLoaded = true;
    _loadingRhinoMode = null;
    await _writeKv(rhinoModeKey, mode.wireValue);
  }

  static Future<HikerAndroidRhinoMode?> getRuleRhinoOverride(String ruleTitle) async {
    final clean = ruleTitle.trim();
    if (clean.isEmpty) return null;
    final cached = _ruleRhinoOverrides[clean];
    if (cached != null) return cached;
    final raw = await _readKv(_ruleKey(clean));
    if (raw == null || raw.trim().isEmpty || raw.trim() == HikerAndroidRhinoMode.auto.wireValue) {
      return null;
    }
    final parsed = HikerAndroidRhinoMode.fromWire(raw);
    _ruleRhinoOverrides[clean] = parsed;
    return parsed;
  }

  static Future<void> saveRuleRhinoOverride(String ruleTitle, HikerAndroidRhinoMode? mode) async {
    final clean = ruleTitle.trim();
    if (clean.isEmpty) return;
    if (mode == null || mode == HikerAndroidRhinoMode.auto) {
      _ruleRhinoOverrides.remove(clean);
      await _writeKv(_ruleKey(clean), '');
      return;
    }
    _ruleRhinoOverrides[clean] = mode;
    await _writeKv(_ruleKey(clean), mode.wireValue);
  }

  static Future<bool> isNativeRhinoDisabledFor(String ruleTitle) async {
    await loadRhinoMode();
    final perRule = await getRuleRhinoOverride(ruleTitle);
    if (perRule == HikerAndroidRhinoMode.disableRhino) return true;
    if (perRule == HikerAndroidRhinoMode.forceRhino) return false;
    return rhinoMode == HikerAndroidRhinoMode.disableRhino;
  }

  static void resetRhinoStateForTesting() {
    rhinoMode = HikerAndroidRhinoMode.disableRhino;
    _ruleRhinoOverrides.clear();
    _loadingRhinoMode = null;
    _rhinoModeLoaded = false;
    _loading = null;
    _loaded = false;
  }

  static Future<bool> capture(HikerRule rule) async {
    await load();
    return rule.nativeJavaCompatibility ??= enabled;
  }
}
