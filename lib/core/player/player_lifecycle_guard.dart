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

/// 统一安全销毁 [player]：先标记销毁状态再异步触发底层释放，避免未捕获异常。
void disposePlayerSafely(Player player) {
  if (isPlayerDisposed(player) && _disposedPlayers[player] == true) {
    return;
  }
  markPlayerDisposed(player);
  unawaited(
    player.dispose().catchError((Object error) {
      debugPrint('[PlayerLifecycleGuard] 安全销毁播放器异常: $error');
    }),
  );
}
