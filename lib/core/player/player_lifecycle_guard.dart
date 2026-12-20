import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// 播放器实例生命周期守卫：标记并查询已触发销毁的 [Player]，避免在退场后继续向已释放的底层发送 FFI 属性/命令。
final Expando<bool> _disposedPlayers = Expando<bool>('dc_player_disposed');

/// 标记 [player] 已进入销毁流程。
void markPlayerDisposed(Player player) {
  _disposedPlayers[player] = true;
}

/// 判断 [player] 是否已经销毁或正在销毁中。
bool isPlayerDisposed(Player player) {
  if (_disposedPlayers[player] == true) return true;
  final platform = player.platform;
  if (platform == null) return false;
  if (platform.isDisposing) return true;
  try {
    return (platform as dynamic).disposed == true;
  } catch (_) {
    return false;
  }
}

/// 在媒体装载期间保持静音。交接后由新持有者控制同一解码器。
Future<bool> openMediaWhileCurrent(
  Player player,
  Media media, {
  required bool Function() isCurrent,
}) async {
  bool canPlay() => isCurrent() && !isPlayerDisposed(player);
  if (!canPlay()) return false;
  try {
    await player.open(media, play: false);
    if (!canPlay()) return false;
    await player.play();
    return canPlay();
  } catch (_) {
    return false;
  }
}

/// 统一安全销毁 [player]：先标记销毁状态并立即静音停流，再异步释放底层实例，避免返回后声音残留或阻塞。
void disposePlayerSafely(Player player) {
  if (isPlayerDisposed(player) && _disposedPlayers[player] == true) {
    return;
  }
  markPlayerDisposed(player);
  unawaited(() async {
    try {
      await player.setVolume(0).timeout(const Duration(milliseconds: 120));
    } catch (_) {}
    try {
      await player.stop().timeout(const Duration(milliseconds: 400));
    } catch (_) {}
    try {
      await player.dispose();
    } catch (error) {
      debugPrint('[PlayerLifecycleGuard] 安全销毁播放器异常: $error');
    }
  }());
}
