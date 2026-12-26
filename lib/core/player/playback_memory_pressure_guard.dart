import 'package:flutter/painting.dart';
import 'episode_preloader_service.dart';
import 'local_media_proxy_relay_cache.dart';
import 'streaming/cenc_range_proxy_service.dart';
import 'streaming/hls_ad_probe_helper.dart';
import 'warm_player_slot.dart';

/// 播放链路统一内存压力与退出回收守卫
///
/// 集中清理 CENC 解密缓存、本地代理接力池、HLS 广告探测缓存、剧集预加载池、
/// 闲置热备 libmpv 实例与全局图片缓存，避免移动端长播或系统告警时触发 OOM / LMK 强杀。
class PlaybackMemoryPressureGuard {
  const PlaybackMemoryPressureGuard._();

  static void trimAllPlaybackCaches({
    bool clearWarmPlayer = true,
    bool clearPreloader = false,
    bool clearImageCache = true,
  }) {
    CencRangeProxyService.clearCache();
    LocalMediaProxyRelayCache.clear();
    HlsAdProbeHelper.clearCache();
    if (clearPreloader) {
      EpisodePreloaderService.instance.clearAll();
    }
    if (clearWarmPlayer) {
      WarmPlayerSlot.instance.clear();
    }
    if (clearImageCache) {
      try {
        final imageCache = PaintingBinding.instance.imageCache;
        imageCache.clearLiveImages();
        imageCache.clear();
      } catch (_) {}
    }
  }
}
