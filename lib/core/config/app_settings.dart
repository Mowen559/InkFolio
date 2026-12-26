import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../updater/release_mirror.dart';
import 'danmaku_preferences.dart';
import 'download_preferences.dart';
import 'rule_override_helpers.dart';
import 'user_agreement_content.dart';

/// 全局客户端运行偏好设置 (AppSettings)
/// 支持响应式通知 (ChangeNotifier) 与 SQLite 本地持久化
class AppSettings extends ChangeNotifier {
  static final AppSettings instance = AppSettings._internal();
  factory AppSettings() => instance;
  AppSettings._internal();

  static const String keyHideRuleSearchInput = '__setting_hide_rule_search_input__';
  static const String keyRuleHideSearchOverrides = '__setting_rule_hide_search_overrides__';
  static const String keyAutoDetectClipboard = '__setting_auto_detect_clipboard__';
  static const String keyEnableMultiLineAggregation = '__setting_enable_multiline_aggregation__';
  static const String keyRuleAggregationOverrides = '__setting_rule_aggregation_overrides__';
  static const String keyAutoPlayOnDetailEnter = '__setting_auto_play_on_detail_enter__';
  static const String keyEnableAgentMcpServer = '__setting_enable_agent_mcp_server__';
  static const String keyEnableLanAgentBridge = '__setting_enable_lan_agent_bridge__';
  static const String keyEnableAgentMcpBackgroundKeepAlive = '__setting_enable_agent_mcp_bg_keepalive__';
  static const String keyAgentPairingToken = '__setting_agent_pairing_token__';
  static const String keyEnableHiker52020Server = '__setting_enable_hiker_52020_server__';
  static const String keyCenterPlayerBottomControls = '__setting_center_player_bottom_controls__';
  static const String keyDanmakuEnabled = '__setting_danmaku_enabled__';
  static const String keyDanmakuDisplayArea = '__setting_danmaku_display_area__';
  static const String keyPlayerAudioDelayMs = '__setting_player_audio_delay_ms__';
  static const String keyTvHwdecMode = '__setting_tv_hwdec_mode__';
  static const String keyUserAgreementAcceptedVersion = '__setting_user_agreement_accepted_version__';
  static const String keyUserAgreementAcceptedAt = '__setting_user_agreement_accepted_at__';
  static const String keyLastSeenAppVersion = '__setting_last_seen_app_version__';
  static const String keyUpdateMirrorPrefix = '__setting_update_mirror_prefix__';
  static const String keyFeatureGuideCompletedVersion = '__setting_feature_guide_completed_version__';
  static const String currentUserAgreementVersion = UserAgreementContent.version;
  static const String currentFeatureGuideVersion = '1';

  bool _hideRuleSearchInput = true; // 默认开启隐藏小程序自带搜索框
  Map<String, bool> _ruleHideSearchOverrides = <String, bool>{};
  bool _autoDetectClipboard = true; // 默认开启剪切板口令检测
  bool _enableMultiLineAggregation = false; // 遵照用户意向，多线路聚合默认关闭，可在设置或详情按需开启
  Map<String, bool> _ruleAggregationOverrides = <String, bool>{};
  bool _autoPlayOnDetailEnter = true; // 进入视频详情页自动在顶部/左栏剧场舞台起播首集，消除二次跳转割裂感
  bool _enableAgentMcpServer = true, _enableLanAgentBridge = false, _enableAgentMcpBackgroundKeepAlive = false, _hasExplicitMcpKeepAlivePref = false, _enableHiker52020Server = false;
  String _agentPairingToken = '';
  bool _centerPlayerBottomControls = false;
  bool _danmakuEnabled = true;
  double _danmakuDisplayArea = 1.0;
  int _playerAudioDelayMs = 0;
  String _tvHwdecMode = 'auto';
  String _acceptedUserAgreementVersion = '';
  String _acceptedUserAgreementAt = '';
  String _lastSeenAppVersion = '';
  String _updateMirrorPrefix = ReleaseMirror.defaultMirrorPrefix;
  String _featureGuideCompletedVersion = '';
  bool _isInitialized = false;

  @visibleForTesting
  static Future<void> Function(String key, String value)? debugVarWriterOverride;

  Future<void> _writeVar(String key, String value) async {
    final override = debugVarWriterOverride;
    if (override != null) {
      await override(key, value);
      return;
    }
    await AppDatabase.instance.putVar(key, value);
  }

  bool get hideRuleSearchInput => _hideRuleSearchInput;
  Map<String, bool> get ruleHideSearchOverrides => Map.unmodifiable(_ruleHideSearchOverrides);
  bool get autoDetectClipboard => _autoDetectClipboard;
  bool get enableMultiLineAggregation => _enableMultiLineAggregation;
  set enableMultiLineAggregation(bool val) => setEnableMultiLineAggregation(val);
  Map<String, bool> get ruleAggregationOverrides => Map.unmodifiable(_ruleAggregationOverrides);
  bool get autoPlayOnDetailEnter => _autoPlayOnDetailEnter;
  bool get enableAgentMcpServer => _enableAgentMcpServer;
  bool get enableLanAgentBridge => _enableLanAgentBridge;
  bool get enableAgentMcpBackgroundKeepAlive => _enableAgentMcpBackgroundKeepAlive;
  String get agentPairingToken => _agentPairingToken;
  bool get enableHiker52020Server => _enableHiker52020Server;
  bool get centerPlayerBottomControls => _centerPlayerBottomControls;
  bool get danmakuEnabled => _danmakuEnabled;
  double get danmakuDisplayArea => _danmakuDisplayArea;
  int get playerAudioDelayMs => _playerAudioDelayMs;
  double get playerAudioDelaySeconds => _playerAudioDelayMs / 1000.0;
  String get tvHwdecMode => _tvHwdecMode;
  bool get hasAcceptedUserAgreement => _acceptedUserAgreementVersion == currentUserAgreementVersion;
  String get acceptedUserAgreementVersion => _acceptedUserAgreementVersion;
  String get acceptedUserAgreementAt => _acceptedUserAgreementAt;
  String get lastSeenAppVersion => _lastSeenAppVersion;
  String get updateMirrorPrefix => _updateMirrorPrefix;
  String get featureGuideCompletedVersion => _featureGuideCompletedVersion;
  bool get hasCompletedFeatureGuide => _featureGuideCompletedVersion == currentFeatureGuideVersion;
  bool get isInitialized => _isInitialized;

  static String generateSecurePairingToken() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz';
    final rand = Random.secure();
    return List.generate(16, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  /// 初始化偏好设置（应用启动时加载；远程配置同步合并后可传入 force=true 热重载）
  Future<void> init({bool force = false}) async {
    if (_isInitialized && !force) return;
    try {
      final valSearch = await AppDatabase.instance.getVar(keyHideRuleSearchInput);
      _hideRuleSearchInput = valSearch == null ? true : (valSearch == '1' || valSearch == 'true');
      _ruleHideSearchOverrides = RuleOverrideHelpers.decode(
        await AppDatabase.instance.getVar(keyRuleHideSearchOverrides),
      );

      final valClip = await AppDatabase.instance.getVar(keyAutoDetectClipboard);
      _autoDetectClipboard = valClip == null ? true : (valClip == '1' || valClip == 'true');

      final valAgg = await AppDatabase.instance.getVar(keyEnableMultiLineAggregation);
      _enableMultiLineAggregation = valAgg != null && (valAgg == '1' || valAgg == 'true');

      final rawOverrides = await AppDatabase.instance.getVar(keyRuleAggregationOverrides);
      _ruleAggregationOverrides = RuleOverrideHelpers.decode(rawOverrides);

      final valAutoPlay = await AppDatabase.instance.getVar(keyAutoPlayOnDetailEnter);
      _autoPlayOnDetailEnter = valAutoPlay == null ? true : (valAutoPlay == '1' || valAutoPlay == 'true');

      final valMcp = await AppDatabase.instance.getVar(keyEnableAgentMcpServer);
      _enableAgentMcpServer = valMcp == null ? true : (valMcp == '1' || valMcp == 'true');

      final valLan = await AppDatabase.instance.getVar(keyEnableLanAgentBridge);
      _enableLanAgentBridge = valLan != null && (valLan == '1' || valLan == 'true');
      final valBgKeep = await AppDatabase.instance.getVar(keyEnableAgentMcpBackgroundKeepAlive);
      _hasExplicitMcpKeepAlivePref = valBgKeep != null;
      _enableAgentMcpBackgroundKeepAlive = valBgKeep == null ? _enableLanAgentBridge : (valBgKeep == '1' || valBgKeep == 'true');

      final val52020 = await AppDatabase.instance.getVar(keyEnableHiker52020Server);
      _enableHiker52020Server = val52020 != null && (val52020 == '1' || val52020 == 'true');

      final valCenterCtrls = await AppDatabase.instance.getVar(keyCenterPlayerBottomControls);
      _centerPlayerBottomControls = valCenterCtrls != null && (valCenterCtrls == '1' || valCenterCtrls == 'true');

      final valDanmaku = await AppDatabase.instance.getVar(keyDanmakuEnabled);
      _danmakuEnabled = valDanmaku == null ? true : (valDanmaku == '1' || valDanmaku == 'true');

      final rawArea = double.tryParse((await AppDatabase.instance.getVar(keyDanmakuDisplayArea)) ?? '');
      _danmakuDisplayArea = (rawArea == null || !rawArea.isFinite) ? 1.0 : rawArea.clamp(0.25, 1.0).toDouble();

      final rawDelay = int.tryParse((await AppDatabase.instance.getVar(keyPlayerAudioDelayMs)) ?? '');
      _playerAudioDelayMs = (rawDelay ?? 0).clamp(-2000, 2000);
      final rawHwdec = (await AppDatabase.instance.getVar(keyTvHwdecMode))?.trim();
      _tvHwdecMode = (rawHwdec != null && rawHwdec.isNotEmpty) ? rawHwdec : 'auto';

      _acceptedUserAgreementVersion = (await AppDatabase.instance.getVar(keyUserAgreementAcceptedVersion))?.trim() ?? '';
      _acceptedUserAgreementAt = (await AppDatabase.instance.getVar(keyUserAgreementAcceptedAt))?.trim() ?? '';
      _lastSeenAppVersion = (await AppDatabase.instance.getVar(keyLastSeenAppVersion))?.trim() ?? '';
      final valMirror = await AppDatabase.instance.getVar(keyUpdateMirrorPrefix);
      _updateMirrorPrefix = valMirror == null ? ReleaseMirror.defaultMirrorPrefix : ReleaseMirror.normalizePrefix(valMirror);
      _featureGuideCompletedVersion = (await AppDatabase.instance.getVar(keyFeatureGuideCompletedVersion))?.trim() ?? '';

      final valToken = await AppDatabase.instance.getVar(keyAgentPairingToken);
      if (valToken != null && valToken.trim().isNotEmpty) {
        _agentPairingToken = valToken.trim();
      } else {
        _agentPairingToken = generateSecurePairingToken();
        await AppDatabase.instance.putVar(keyAgentPairingToken, _agentPairingToken);
      }
      await DownloadPreferences.instance.load();
      await DanmakuPreferences.instance.load();
    } catch (_) {
      _hideRuleSearchInput = true;
      _ruleHideSearchOverrides = <String, bool>{};
      _autoDetectClipboard = true;
      _enableMultiLineAggregation = false;
      _ruleAggregationOverrides = <String, bool>{};
      _autoPlayOnDetailEnter = true;
      _enableAgentMcpServer = true; _enableLanAgentBridge = false; _enableAgentMcpBackgroundKeepAlive = false; _hasExplicitMcpKeepAlivePref = false; _enableHiker52020Server = false;
      _centerPlayerBottomControls = false;
      _danmakuEnabled = true;
      _danmakuDisplayArea = 1.0;
      _playerAudioDelayMs = 0;
      _tvHwdecMode = 'auto';
      _acceptedUserAgreementVersion = '';
      _acceptedUserAgreementAt = '';
      _lastSeenAppVersion = '';
      _updateMirrorPrefix = ReleaseMirror.defaultMirrorPrefix;
      _featureGuideCompletedVersion = '';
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
    if (enabled && !_hasExplicitMcpKeepAlivePref) _enableAgentMcpBackgroundKeepAlive = true;
    if (enabled && _agentPairingToken.isEmpty) {
      _agentPairingToken = generateSecurePairingToken();
      try { await AppDatabase.instance.putVar(keyAgentPairingToken, _agentPairingToken); } catch (_) {}
    }
    notifyListeners();
    try { await AppDatabase.instance.putVar(keyEnableLanAgentBridge, enabled ? '1' : '0'); } catch (_) {}
  }
  Future<void> setEnableAgentMcpBackgroundKeepAlive(bool enabled) async {
    _hasExplicitMcpKeepAlivePref = true;
    if (_enableAgentMcpBackgroundKeepAlive == enabled) return;
    _enableAgentMcpBackgroundKeepAlive = enabled;
    notifyListeners();
    try { await _writeVar(keyEnableAgentMcpBackgroundKeepAlive, enabled ? '1' : '0'); } catch (_) {}
  }

  /// 设置是否开启海阔 52020 传统兼容端口（默认 false；开启后支持旧工具与无令牌局域网调试）
  Future<void> setEnableHiker52020Server(bool enabled) async {
    if (_enableHiker52020Server == enabled) return;
    _enableHiker52020Server = enabled;
    notifyListeners();
    try {
      await _writeVar(keyEnableHiker52020Server, enabled ? '1' : '0');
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

  /// 查询指定规则/小程序是否启用聚合模式（显式单规则覆盖优先，否则跟随全局）
  bool isAggregationEnabledForRule(String? ruleTitleOrId) =>
      RuleOverrideHelpers.resolve(_ruleAggregationOverrides, _enableMultiLineAggregation, ruleTitleOrId);

  /// 获取单规则覆盖值（null 表示跟随全局设置）
  bool? getRuleAggregationOverride(String? ruleTitleOrId) =>
      RuleOverrideHelpers.getOverride(_ruleAggregationOverrides, ruleTitleOrId);

  /// 设置或清除指定规则/小程序的聚合模式覆盖开关
  Future<void> setRuleAggregationOverride(String ruleTitleOrId, bool? enabled) async {
    final next = RuleOverrideHelpers.applySingle(_ruleAggregationOverrides, ruleTitleOrId, enabled);
    if (next == null) return;
    _ruleAggregationOverrides = next;
    notifyListeners();
    try {
      await _writeVar(keyRuleAggregationOverrides, jsonEncode(next));
    } catch (_) {}
  }

  /// 批量设置多个规则/小程序的聚合模式覆盖开关（null 表示清除独立覆盖）
  Future<void> setRuleAggregationOverridesBatch(Map<String, bool?> updates) async {
    final next = RuleOverrideHelpers.applyBatch(_ruleAggregationOverrides, updates);
    if (next == null) return;
    _ruleAggregationOverrides = next;
    notifyListeners();
    try {
      await _writeVar(keyRuleAggregationOverrides, jsonEncode(next));
    } catch (_) {}
  }

  /// 显式判定非视频小程序（小说/阅读/漫画/听书/音乐/工具/网盘/图文等），严禁展示视频播放窗口
  static bool isExplicitNonVideoRule(HikerRule rule) {
    final group = (rule.group ?? '').trim().toLowerCase();
    final type = (rule.type ?? '').trim().toLowerCase();
    final colType = rule.colType.trim().toLowerCase();
    final title = rule.title.trim().toLowerCase();
    const excludedTypes = {'read', 'novel', 'comic', 'cartoon', 'manga', 'manhua', 'picture', 'image', 'music', 'audio', 'tool'};
    if (excludedTypes.contains(type)) return true;
    if (RegExp(r'novel|book|comic|cartoon|manga|music|audio|^rich_text|^long_text').hasMatch(colType)) return true;
    final excludedGroupRe = RegExp(
      r'(?:阅读|小说|书架|漫画|漫改|韩漫|日漫|国漫|漫蛙|看漫|听书|有声|音乐|音频|电台|工具|网盘|云盘|图片|图库|图集|壁纸|资讯|新闻|comic|manga|novel|book|audio|music)',
      caseSensitive: false,
    );
    if (group.isNotEmpty && excludedGroupRe.hasMatch(group)) return true;
    if (title.isNotEmpty &&
        RegExp(r'(?:漫画|韩漫|日漫|国漫|漫蛙|看漫|comic|manga|小说|听书|有声书|图库|壁纸)', caseSensitive: false).hasMatch(title) &&
        !RegExp(r'(?:动画|动漫|电影|电视剧|短剧|影视|影院|视频)').hasMatch(title)) return true;
    final code = '${rule.findRule ?? ''}\n${rule.detailFindRule ?? ''}\n${rule.sdetailFindRule ?? ''}'.toLowerCase();
    return code.contains('pics://') || code.contains('comic://') || code.contains('read://');
  }

  /// 基于规则自身元数据（group/type/colType/title）动态识别影视/动漫规则，零硬编码三方名称
  static bool isLikelyVideoOrAnimeRule(HikerRule rule) {
    if (isExplicitNonVideoRule(rule)) return false;
    if (rule.isDeepApp) return true;
    final group = (rule.group ?? '').trim().toLowerCase();
    final type = (rule.type ?? '').trim().toLowerCase();
    final colType = rule.colType.trim().toLowerCase();
    final title = rule.title.trim().toLowerCase();

    final videoSemanticRe = RegExp(r'(?:影视|电影|剧集|电视剧|追剧|动漫|动画|番剧|短剧|视频|影院|综艺|纪录|记录|美剧|韩剧|日剧|弹幕|vod|tv)');
    if (group.isNotEmpty && videoSemanticRe.hasMatch(group)) return true;
    if (title.isNotEmpty && videoSemanticRe.hasMatch(title)) return true;

    final isDefaultGroup = group.isEmpty || group == '默认' || group == 'default';
    if (isDefaultGroup) {
      return type == 'video' ||
          type == 'movie' ||
          colType.startsWith('movie') ||
          colType.startsWith('video');
    }
    return false;
  }

  /// 设置是否启用多线路智能聚合 (可选项)
  Future<void> setEnableMultiLineAggregation(bool enabled) async {
    if (_enableMultiLineAggregation == enabled) return;
    _enableMultiLineAggregation = enabled;
    notifyListeners();
    try {
      await _writeVar(keyEnableMultiLineAggregation, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 设置进入视频详情页时是否自动在停靠舞台起播
  Future<void> setAutoPlayOnDetailEnter(bool enabled) async {
    if (_autoPlayOnDetailEnter == enabled) return;
    _autoPlayOnDetailEnter = enabled;
    notifyListeners();
    try {
      await _writeVar(keyAutoPlayOnDetailEnter, enabled ? '1' : '0');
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

  /// 查询指定规则/小程序是否隐藏自带搜索框（单规则覆盖优先，否则跟随全局）
  bool isHideRuleSearchInputForRule(String? ruleTitleOrId) =>
      RuleOverrideHelpers.resolve(_ruleHideSearchOverrides, _hideRuleSearchInput, ruleTitleOrId);

  bool? getRuleHideSearchOverride(String? ruleTitleOrId) =>
      RuleOverrideHelpers.getOverride(_ruleHideSearchOverrides, ruleTitleOrId);

  Future<void> setRuleHideSearchOverride(String ruleTitleOrId, bool? hide) async {
    final next = RuleOverrideHelpers.applySingle(_ruleHideSearchOverrides, ruleTitleOrId, hide);
    if (next == null) return;
    _ruleHideSearchOverrides = next;
    notifyListeners();
    try {
      await _writeVar(keyRuleHideSearchOverrides, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> setRuleHideSearchOverridesBatch(Map<String, bool?> updates) async {
    final next = RuleOverrideHelpers.applyBatch(_ruleHideSearchOverrides, updates);
    if (next == null) return;
    _ruleHideSearchOverrides = next;
    notifyListeners();
    try {
      await _writeVar(keyRuleHideSearchOverrides, jsonEncode(next));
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

  /// 设置视频播放器底部播控按钮（暂停/上一集/下一集）居中（true）或偏左（false）
  Future<void> setCenterPlayerBottomControls(bool centered) async {
    if (_centerPlayerBottomControls == centered) return;
    _centerPlayerBottomControls = centered;
    notifyListeners();
    try {
      await _writeVar(keyCenterPlayerBottomControls, centered ? '1' : '0');
    } catch (_) {}
  }

  /// 持久化视频播放器弹幕开关（关闭后下次打开视频保持关闭）
  Future<void> setDanmakuEnabled(bool enabled) async {
    if (_danmakuEnabled == enabled) return;
    _danmakuEnabled = enabled;
    notifyListeners();
    try {
      await _writeVar(keyDanmakuEnabled, enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 持久化弹幕显示区域比例（0.25 ~ 1.0，默认 1.0 全屏）
  Future<void> setDanmakuDisplayArea(double area) async {
    final normalized = (area.isFinite ? area : 1.0).clamp(0.25, 1.0).toDouble();
    if ((_danmakuDisplayArea - normalized).abs() < 0.001) return;
    _danmakuDisplayArea = normalized;
    notifyListeners();
    try {
      await _writeVar(keyDanmakuDisplayArea, normalized.toStringAsFixed(2));
    } catch (_) {}
  }

  /// 持久化播放器音画延迟微调（毫秒，范围 -2000ms ~ +2000ms）
  Future<void> setPlayerAudioDelayMs(int delayMs) async {
    final clamped = delayMs.clamp(-2000, 2000);
    if (_playerAudioDelayMs == clamped) return;
    _playerAudioDelayMs = clamped;
    notifyListeners();
    try {
      await _writeVar(keyPlayerAudioDelayMs, clamped.toString());
    } catch (_) {}
  }

  /// 持久化 TV 端 / 移动端的解码模式覆盖（auto / mediacodec-copy / mediacodec / no）
  Future<void> setTvHwdecMode(String mode) async {
    final normalized = mode.trim().isEmpty ? 'auto' : mode.trim();
    if (_tvHwdecMode == normalized) return;
    _tvHwdecMode = normalized;
    notifyListeners();
    try {
      await _writeVar(keyTvHwdecMode, normalized);
    } catch (_) {}
  }

  /// 记录用户已确认当前版本用户协议与免责声明
  Future<void> acceptUserAgreement() async {
    final nowIso = DateTime.now().toIso8601String();
    _acceptedUserAgreementVersion = currentUserAgreementVersion;
    _acceptedUserAgreementAt = nowIso;
    notifyListeners();
    try {
      await _writeVar(keyUserAgreementAcceptedVersion, currentUserAgreementVersion);
      await _writeVar(keyUserAgreementAcceptedAt, nowIso);
    } catch (_) {}
  }

  /// 记录当前已读版本，确保每次版本升级后自动弹窗仅显示一次
  Future<void> markAppVersionSeen(String version) async {
    final norm = version.trim();
    if (norm.isEmpty || _lastSeenAppVersion == norm) return;
    _lastSeenAppVersion = norm;
    notifyListeners();
    try { await _writeVar(keyLastSeenAppVersion, norm); } catch (_) {}
  }

  /// 设置 GitHub 下载加速镜像前缀（空串代表官方直连）
  Future<void> setUpdateMirrorPrefix(String prefix) async {
    final norm = ReleaseMirror.normalizePrefix(prefix);
    if (_updateMirrorPrefix == norm) return;
    _updateMirrorPrefix = norm;
    notifyListeners();
    try { await _writeVar(keyUpdateMirrorPrefix, norm); } catch (_) {}
  }

  /// 标记当前版本新手功能引导已完成或已跳过
  Future<void> markFeatureGuideCompleted() async {
    if (_featureGuideCompletedVersion == currentFeatureGuideVersion) return;
    _featureGuideCompletedVersion = currentFeatureGuideVersion; notifyListeners();
    try { await _writeVar(keyFeatureGuideCompletedVersion, currentFeatureGuideVersion); } catch (_) {}
  }
  /// 重置新手功能引导状态（用于测试或重放重置）
  Future<void> resetFeatureGuide() async {
    if (_featureGuideCompletedVersion.isEmpty) return;
    _featureGuideCompletedVersion = ''; notifyListeners();
    try { await _writeVar(keyFeatureGuideCompletedVersion, ''); } catch (_) {}
  }
  /// 仅用于测试重置或注入协议确认状态
  @visibleForTesting
  Future<void> setUserAgreementStateForTest({
    String version = '', String acceptedAt = '', String? lastSeenVersion, String? featureGuideVersion, bool persist = true,
  }) async {
    _acceptedUserAgreementVersion = version; _acceptedUserAgreementAt = acceptedAt;
    if (lastSeenVersion != null) _lastSeenAppVersion = lastSeenVersion;
    if (featureGuideVersion != null) _featureGuideCompletedVersion = featureGuideVersion;
    _isInitialized = true; notifyListeners();
    if (persist) {
      await _writeVar(keyUserAgreementAcceptedVersion, version);
      await _writeVar(keyUserAgreementAcceptedAt, acceptedAt);
      if (lastSeenVersion != null) await _writeVar(keyLastSeenAppVersion, lastSeenVersion);
      if (featureGuideVersion != null) await _writeVar(keyFeatureGuideCompletedVersion, featureGuideVersion);
    }
  }
}
