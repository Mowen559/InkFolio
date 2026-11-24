import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 全局客户端运行偏好设置 (AppSettings)
/// 支持响应式通知 (ChangeNotifier) 与 SQLite 本地持久化
class AppSettings extends ChangeNotifier {
  static final AppSettings instance = AppSettings._internal();
  factory AppSettings() => instance;
  AppSettings._internal();

  static const String keyHideRuleSearchInput = '__setting_hide_rule_search_input__';
  static const String keyAutoDetectClipboard = '__setting_auto_detect_clipboard__';
  static const String keyEnableMultiLineAggregation = '__setting_enable_multiline_aggregation__';

  bool _hideRuleSearchInput = true; // 默认开启隐藏小程序自带搜索框
  bool _autoDetectClipboard = true; // 默认开启剪切板口令检测
  bool _enableMultiLineAggregation = false; // 遵照用户意向，多线路聚合作为可选项（默认不强行合并）
  bool _isInitialized = false;

  bool get hideRuleSearchInput => _hideRuleSearchInput;
  bool get autoDetectClipboard => _autoDetectClipboard;
  bool get enableMultiLineAggregation => _enableMultiLineAggregation;
  set enableMultiLineAggregation(bool val) => setEnableMultiLineAggregation(val);
  bool get isInitialized => _isInitialized;

  /// 初始化偏好设置（应用启动时加载）
  Future<void> init() async {
    if (_isInitialized) return;
    try {
      final valSearch = await AppDatabase.instance.getVar(keyHideRuleSearchInput);
      if (valSearch != null) {
        _hideRuleSearchInput = valSearch == '1' || valSearch == 'true';
      } else {
        _hideRuleSearchInput = true; // 默认开启隐藏
      }

      final valClip = await AppDatabase.instance.getVar(keyAutoDetectClipboard);
      if (valClip != null) {
        _autoDetectClipboard = valClip == '1' || valClip == 'true';
      } else {
        _autoDetectClipboard = true; // 默认开启剪贴板检测
      }

      final valAgg = await AppDatabase.instance.getVar(keyEnableMultiLineAggregation);
      if (valAgg != null) {
        _enableMultiLineAggregation = valAgg == '1' || valAgg == 'true';
      } else {
        _enableMultiLineAggregation = false; // 默认不强行聚合
      }
    } catch (_) {
      _hideRuleSearchInput = true;
      _autoDetectClipboard = true;
      _enableMultiLineAggregation = false;
    }
    _isInitialized = true;
    notifyListeners();
  }

  /// 设置是否启用多线路智能聚合 (可选项)
  Future<void> setEnableMultiLineAggregation(bool enabled) async {
    if (_enableMultiLineAggregation == enabled) return;
    _enableMultiLineAggregation = enabled;
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyEnableMultiLineAggregation, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 设置是否开启剪切板规则口令检测
  Future<void> setAutoDetectClipboard(bool enabled) async {
    if (_autoDetectClipboard == enabled) return;
    _autoDetectClipboard = enabled;
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyAutoDetectClipboard, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 设置是否隐藏小程序自带搜索框
  Future<void> setHideRuleSearchInput(bool hide) async {
    if (_hideRuleSearchInput == hide) return;
    _hideRuleSearchInput = hide;
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyHideRuleSearchInput, hide ? '1' : '0');
    } catch (_) {}
  }
}
