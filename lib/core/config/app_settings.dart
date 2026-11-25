import 'dart:math';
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
  static const String keyEnableAgentMcpServer = '__setting_enable_agent_mcp_server__';
  static const String keyEnableLanAgentBridge = '__setting_enable_lan_agent_bridge__';
  static const String keyAgentPairingToken = '__setting_agent_pairing_token__';

  bool _hideRuleSearchInput = true; // 默认开启隐藏小程序自带搜索框
  bool _autoDetectClipboard = true; // 默认开启剪切板口令检测
  bool _enableMultiLineAggregation = false; // 遵照用户意向，多线路聚合作为可选项（默认不强行合并）
  bool _enableAgentMcpServer = true; // 本地 MCP 网关总开关（支持完全关闭并释放端口）
  bool _enableLanAgentBridge = false; // 默认严禁开放局域网端口，仅监听 127.0.0.1
  String _agentPairingToken = '';
  bool _isInitialized = false;

  bool get hideRuleSearchInput => _hideRuleSearchInput;
  bool get autoDetectClipboard => _autoDetectClipboard;
  bool get enableMultiLineAggregation => _enableMultiLineAggregation;
  set enableMultiLineAggregation(bool val) => setEnableMultiLineAggregation(val);
  bool get enableAgentMcpServer => _enableAgentMcpServer;
  bool get enableLanAgentBridge => _enableLanAgentBridge;
  String get agentPairingToken => _agentPairingToken;
  bool get isInitialized => _isInitialized;

  static String generateSecurePairingToken() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz';
    final rand = Random.secure();
    return List.generate(16, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  /// 初始化偏好设置（应用启动时加载）
  Future<void> init() async {
    if (_isInitialized) return;
    try {
      final valSearch = await AppDatabase.instance.getVar(keyHideRuleSearchInput);
      _hideRuleSearchInput = valSearch == null ? true : (valSearch == '1' || valSearch == 'true');

      final valClip = await AppDatabase.instance.getVar(keyAutoDetectClipboard);
      _autoDetectClipboard = valClip == null ? true : (valClip == '1' || valClip == 'true');

      final valAgg = await AppDatabase.instance.getVar(keyEnableMultiLineAggregation);
      _enableMultiLineAggregation = valAgg != null && (valAgg == '1' || valAgg == 'true');

      final valMcp = await AppDatabase.instance.getVar(keyEnableAgentMcpServer);
      _enableAgentMcpServer = valMcp == null ? true : (valMcp == '1' || valMcp == 'true');

      final valLan = await AppDatabase.instance.getVar(keyEnableLanAgentBridge);
      _enableLanAgentBridge = valLan != null && (valLan == '1' || valLan == 'true');

      final valToken = await AppDatabase.instance.getVar(keyAgentPairingToken);
      if (valToken != null && valToken.trim().isNotEmpty) {
        _agentPairingToken = valToken.trim();
      } else {
        _agentPairingToken = generateSecurePairingToken();
        await AppDatabase.instance.putVar(keyAgentPairingToken, _agentPairingToken);
      }
    } catch (_) {
      _hideRuleSearchInput = true;
      _autoDetectClipboard = true;
      _enableMultiLineAggregation = false;
      _enableAgentMcpServer = true;
      _enableLanAgentBridge = false;
      if (_agentPairingToken.isEmpty) _agentPairingToken = generateSecurePairingToken();
    }
    _isInitialized = true;
    notifyListeners();
  }

  /// 设置是否启用本地 MCP 网关总开关（关闭后完全停服并释放端口）
  Future<void> setEnableAgentMcpServer(bool enabled) async {
    if (_enableAgentMcpServer == enabled) return;
    _enableAgentMcpServer = enabled;
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyEnableAgentMcpServer, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 设置是否允许局域网 AI 接入（默认 false，仅限本机回环）
  Future<void> setEnableLanAgentBridge(bool enabled) async {
    if (_enableLanAgentBridge == enabled) return;
    _enableLanAgentBridge = enabled;
    if (enabled && _agentPairingToken.isEmpty) {
      _agentPairingToken = generateSecurePairingToken();
      try {
        await AppDatabase.instance.putVar(keyAgentPairingToken, _agentPairingToken);
      } catch (_) {}
    }
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyEnableLanAgentBridge, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 刷新局域网 AI 接入配对令牌
  Future<String> regenerateAgentPairingToken() async {
    _agentPairingToken = generateSecurePairingToken();
    notifyListeners();
    try {
      await AppDatabase.instance.putVar(keyAgentPairingToken, _agentPairingToken);
    } catch (_) {}
    return _agentPairingToken;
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
