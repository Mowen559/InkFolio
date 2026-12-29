import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../device/tv_edition_profile.dart';
import 'player_config.dart';
import 'player_lifecycle_guard.dart';

typedef WarmPlayerBundle = ({Player player, VideoController controller});

/// 播放器纯净热备单槽位（Clean Single-Slot Pre-warmer）
///
/// 仅在空闲时预先准备最多 1 个从未加载任何流媒体的全新 `(Player, VideoController)` 实例，
/// 提前消化 libmpv 与 GPU 表面初始化；被 `PlayerPage` 领走即置空，退出播放时照常销毁，绝不回收脏实例。
class WarmPlayerSlot {
  WarmPlayerSlot._();
  static final WarmPlayerSlot instance = WarmPlayerSlot._();

  WarmPlayerBundle? _slot;
  bool _warming = false;
  Timer? _replenishTimer;

  @visibleForTesting
  WarmPlayerBundle Function()? debugFactoryOverride;

  @visibleForTesting
  bool? debugIsMobileOverride;

  @visibleForTesting
  bool get hasWarmSlot => _slot != null;

  bool get _isMobile =>
      debugIsMobileOverride ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  bool get _canCreateNative =>
      debugFactoryOverride != null || (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST'));

  void scheduleWarmUp({Duration delay = const Duration(milliseconds: 500)}) {
    // 移动端与 TV 专版内存紧张，退出播放器后不再后台常驻闲置 libmpv 实例（避免多实例叠加 OOM）
    if (kIsWeb || _isMobile || !TvEditionProfile.enableWarmPlayerSlot || _slot != null || _warming || !_canCreateNative) return;
    _replenishTimer?.cancel();
    _replenishTimer = Timer(delay, () {
      unawaited(warmUp());
    });
  }

  Future<void> warmUp() async {
    if (!TvEditionProfile.enableWarmPlayerSlot || _slot != null || _warming || !_canCreateNative) return;
    _warming = true;
    try {
      final WarmPlayerBundle bundle;
      if (debugFactoryOverride != null) {
        bundle = debugFactoryOverride!();
      } else {
        final player = Player(
          configuration: buildDeepCloudPlayerConfiguration(title: 'DeepCloud Player'),
        );
        final controller = VideoController(player);
        unawaited(configurePlayerDirectAndUa(player).catchError((_) {}));
        bundle = (player: player, controller: controller);
      }
      _slot = bundle;
    } catch (e) {
      debugPrint('[WarmPlayerSlot] 预热纯净播放器失败，回退冷创建: $e');
    } finally {
      _warming = false;
    }
  }

  WarmPlayerBundle? takeWarm() {
    _replenishTimer?.cancel();
    _replenishTimer = null;
    final picked = _slot;
    _slot = null;
    return picked;
  }

  void clear() {
    _replenishTimer?.cancel();
    _replenishTimer = null;
    final existing = _slot;
    _slot = null;
    if (existing != null) {
      disposePlayerSafely(existing.player);
    }
  }
}
