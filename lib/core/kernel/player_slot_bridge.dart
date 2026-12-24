import 'package:flutter/foundation.dart';

/// 向 `player.*` 插槽提供的脱敏只读播放上下文快照
///
/// 安全红线：严禁携带 `playUrl`、`headers`、`Cookie` 等私密鉴权信息。
@immutable
class PlayerSlotContextSnapshot {
  final String mediaType;
  final String title;
  final String seriesTitle;
  final String episodeTitle;
  final String year;
  final String coverUrl;
  final String detailUrl;
  final String artist;
  final String album;
  final Map<String, String> externalIds;
  final int positionMs;
  final int durationMs;
  final bool paused;
  final double playbackRate;
  final bool fullscreen;
  final String ruleTitle;

  const PlayerSlotContextSnapshot({
    this.mediaType = 'video',
    this.title = '',
    this.seriesTitle = '',
    this.episodeTitle = '',
    this.year = '',
    this.coverUrl = '',
    this.detailUrl = '',
    this.artist = '',
    this.album = '',
    this.externalIds = const {},
    this.positionMs = 0,
    this.durationMs = 0,
    this.paused = true,
    this.playbackRate = 1.0,
    this.fullscreen = false,
    this.ruleTitle = '',
  });

  /// 媒体身份键：仅在影片/剧集/曲目切换时变化，纯播放进度跳动保持不变。
  String get mediaIdentityKey =>
      '$mediaType|$seriesTitle|$title|$episodeTitle|$artist|$detailUrl';

  Map<String, dynamic> toJson() => {
        'mediaType': mediaType,
        'title': title,
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        'year': year,
        'coverUrl': coverUrl,
        'detailUrl': detailUrl,
        'artist': artist,
        'album': album,
        'externalIds': Map<String, String>.from(externalIds),
        'positionMs': positionMs,
        'durationMs': durationMs,
        'paused': paused,
        'playbackRate': playbackRate,
        'fullscreen': fullscreen,
        'ruleTitle': ruleTitle,
      };
}

typedef PlayerSlotCommandHandler = Future<bool> Function(
  String command,
  Map<String, dynamic> payload,
);

/// 播放器插槽受控上下文桥（节流只读脱敏快照 + token 所有权守卫 + 白名单控制命令）
class PlayerSlotBridge {
  PlayerSlotBridge._();
  static final PlayerSlotBridge instance = PlayerSlotBridge._();

  static const Set<String> allowedCommands = {
    'play',
    'pause',
    'seek',
    'sendDanmaku',
    'setSpeed',
  };

  final ValueNotifier<PlayerSlotContextSnapshot> snapshotNotifier =
      ValueNotifier<PlayerSlotContextSnapshot>(const PlayerSlotContextSnapshot());

  PlayerSlotCommandHandler? _activeHandler;
  int _nextToken = 1;
  int? _activeToken;
  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);

  /// 绑定当前活跃播放器命令处理器，返回所有权 `token`（供安全解绑，防重叠切页误清）
  int attachHandler(PlayerSlotCommandHandler handler) {
    final token = _nextToken++;
    _activeHandler = handler;
    _activeToken = token;
    return token;
  }

  /// 仅当 `token` 与当前活跃句柄一致时才清空处理器，杜绝旧引擎 `dispose` 误清新引擎
  void detachHandler(int? token) {
    if (token == null || _activeToken != token) return;
    _activeHandler = null;
    _activeToken = null;
  }

  /// 按 ~4Hz 节流广播脱敏播放快照；媒体身份变化或状态切换时自动立即推送
  void publishSnapshot(PlayerSlotContextSnapshot snap, {bool force = false}) {
    final identityChanged =
        snapshotNotifier.value.mediaIdentityKey != snap.mediaIdentityKey;
    final now = DateTime.now();
    if (!force &&
        !identityChanged &&
        now.difference(_lastPush).inMilliseconds < 250) {
      return;
    }
    _lastPush = now;
    snapshotNotifier.value = snap;
  }

  /// 执行来自插槽的受控命令（校验 `player.control` 权限与白名单）
  Future<({bool ok, String message})> dispatchCommand({
    required String command,
    required List<String> grantedPermissions,
    Map<String, dynamic> payload = const {},
  }) async {
    final cleanCmd = command.trim();
    if (!grantedPermissions.contains('player.control')) {
      return (ok: false, message: '未授权 player.control 权限');
    }
    if (!allowedCommands.contains(cleanCmd)) {
      return (ok: false, message: '命令不在白名单内: $cleanCmd');
    }
    final handler = _activeHandler;
    if (handler == null) {
      return (ok: false, message: '当前没有活跃播放器会话');
    }
    final ok = await handler(cleanCmd, payload);
    return (ok: ok, message: ok ? 'ok' : '命令执行被播放器拒绝');
  }

  @visibleForTesting
  void resetForTest() {
    _activeHandler = null;
    _activeToken = null;
    _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
    snapshotNotifier.value = const PlayerSlotContextSnapshot();
  }
}
