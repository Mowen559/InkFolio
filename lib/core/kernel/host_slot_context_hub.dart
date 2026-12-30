import 'dart:async';
import 'package:flutter/foundation.dart';
import 'custom_slot_models.dart';
import 'player_slot_bridge.dart';

typedef SlotEventListener = void Function(String eventName, Map<String, dynamic> payload);
typedef SlotInvokeHandler = FutureOr<dynamic> Function(String method, Map<String, dynamic> params);

/// 宿主插槽全局只读上下文与子向父双向事件中枢
///
/// - 统一向所有 `dsl` / `webBundle` / `custom.*` 插槽提供脱敏只读 `host` 快照（当前规则、域、主题、在播媒体元数据）；
/// - 严禁携带任何播放直链、Header、Cookie 或鉴权 Token；
/// - 管理 `slot_ch_<seq>` 双向事件通道，支持子插槽通过 `slotEmit` / `slot.emit` 回调父 `<ExtensionSlot>`。
class HostSlotContextHub extends ChangeNotifier {
  HostSlotContextHub._();
  static final HostSlotContextHub instance = HostSlotContextHub._();

  String _surface = 'home';
  String _currentRuleId = '';
  String _currentRuleTitle = '';
  String _themeBrightness = 'dark';
  int _channelSeq = 0;
  final Map<String, SlotEventListener> _eventChannels = {};
  final Map<String, SlotInvokeHandler> _invokeHandlers = {};

  String get surface => _surface;
  String get currentRuleId => _currentRuleId;
  String get currentRuleTitle => _currentRuleTitle;
  String get themeBrightness => _themeBrightness;

  /// 更新宿主只读上下文（仅在值变化时通知监听方；[silent] 为 true 时供 build 期安全写入）
  void updateHostContext({
    String? surface,
    String? currentRuleId,
    String? currentRuleTitle,
    String? themeBrightness,
    bool silent = false,
  }) {
    var changed = false;
    if (surface != null && surface != _surface) {
      _surface = surface;
      changed = true;
    }
    if (currentRuleId != null && currentRuleId != _currentRuleId) {
      _currentRuleId = currentRuleId;
      changed = true;
    }
    if (currentRuleTitle != null && currentRuleTitle != _currentRuleTitle) {
      _currentRuleTitle = currentRuleTitle;
      changed = true;
    }
    if (themeBrightness != null && themeBrightness != _themeBrightness) {
      _themeBrightness = themeBrightness;
      changed = true;
    }
    if (changed && !silent) {
      notifyListeners();
    }
  }

  /// 生成脱敏不可变宿主快照（如有在播媒体则自动附带脱敏 `activeMedia`）
  Map<String, dynamic> buildHostSnapshot({bool includeActiveMedia = true}) {
    final snap = PlayerSlotBridge.instance.snapshotNotifier.value;
    return Map<String, dynamic>.unmodifiable({
      'surface': _surface,
      'currentRuleId': _currentRuleId,
      'currentRuleTitle': _currentRuleTitle,
      'themeBrightness': _themeBrightness,
      if (includeActiveMedia && snap.title.trim().isNotEmpty) 'activeMedia': snap.toJson(),
    });
  }

  /// 判定插槽是否属于播放器域（涵盖 `player.*` 与归属视频/音频播放器域的 `custom.*`）
  static bool isPlayerDomainSlot(String slotName) {
    final clean = slotName.trim();
    if (clean.startsWith('player.')) return true;
    if (!clean.startsWith('custom.')) return false;
    final def = UserCustomSlotStore.instance.findById(clean);
    return def?.domain == CustomSlotDomainKey.videoPlayer ||
        def?.domain == CustomSlotDomainKey.audioPlayer;
  }

  String registerEventChannel(SlotEventListener listener) {
    final id = 'slot_ch_${++_channelSeq}';
    _eventChannels[id] = listener;
    return id;
  }

  void unregisterEventChannel(String? channelId) {
    if (channelId == null || channelId.isEmpty) return;
    _eventChannels.remove(channelId);
  }

  bool emitToChannel(
    String? channelId,
    String eventName,
    Map<String, dynamic> payload,
  ) {
    if (channelId == null || channelId.isEmpty) return false;
    final cb = _eventChannels[channelId];
    if (cb == null) return false;
    cb(eventName.trim().isEmpty ? 'message' : eventName.trim(), Map<String, dynamic>.from(payload));
    return true;
  }

  void registerInvokeHandler(String key, SlotInvokeHandler handler) {
    final clean = key.trim();
    if (clean.isEmpty) return;
    _invokeHandlers[clean] = handler;
  }

  void unregisterInvokeHandler(String key) {
    _invokeHandlers.remove(key.trim());
  }

  Future<({bool ok, dynamic data, String? error, bool timedOut})> invokeSlotMethod({
    required String slotId,
    required String pluginId,
    required String method,
    required Map<String, dynamic> params,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final handler = (slotId.isNotEmpty ? _invokeHandlers[slotId] : null) ??
        (pluginId.isNotEmpty ? _invokeHandlers[pluginId] : null);
    if (handler == null) {
      return (ok: false, data: null, error: '未挂载目标插槽处理器 (${slotId.isNotEmpty ? slotId : pluginId})', timedOut: false);
    }
    try {
      final result = await Future<dynamic>.sync(() => handler(method, Map<String, dynamic>.from(params)))
          .timeout(timeout);
      return (ok: true, data: result, error: null, timedOut: false);
    } on TimeoutException {
      return (ok: false, data: null, error: '插槽调用超时 ($method)', timedOut: true);
    } catch (e) {
      return (ok: false, data: null, error: '$e', timedOut: false);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _surface = 'home';
    _currentRuleId = '';
    _currentRuleTitle = '';
    _themeBrightness = 'dark';
    _channelSeq = 0;
    _eventChannels.clear();
    _invokeHandlers.clear();
  }
}
