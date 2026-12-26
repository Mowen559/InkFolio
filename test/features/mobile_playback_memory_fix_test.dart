import 'dart:typed_data';
import 'package:deepcloud_mobile/core/config/danmaku_preferences.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_relay_cache.dart';
import 'package:deepcloud_mobile/core/player/playback_memory_pressure_guard.dart';
import 'package:deepcloud_mobile/core/player/streaming/cenc_range_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/warm_player_slot.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_renderer_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('移动端长时间播放 OOM 与原生内存泄漏修复回归测试', () {
    test('DanmakuPainterCache 在 LRU 驱逐与 clear() 时安全释放 TextPainter', () {
      final cache = DanmakuPainterCache();
      for (var i = 0; i < 430; i++) {
        final pair = cache.obtain(
          item: DanmakuItem(
            time: i.toDouble(),
            text: '弹幕$i',
            mode: 1,
            color: Colors.white,
          ),
          fontSize: 15.0,
          colorMode: DanmakuColorMode.white,
        );
        expect(pair.width, greaterThan(0));
      }
      expect(cache.length, 420);
      cache.clear();
      expect(cache.length, 0);
    });

    test('PlaybackMemoryPressureGuard 集中清理全部播放缓存', () {
      LocalMediaProxyRelayCache.put(
        url: 'https://cdn.example.com/seg1.ts',
        bytes: Uint8List.fromList(List.filled(64, 7)),
        contentType: 'video/mp2t',
      );
      expect(LocalMediaProxyRelayCache.entryCount, 1);

      PlaybackMemoryPressureGuard.trimAllPlaybackCaches(
        clearWarmPlayer: true,
        clearPreloader: true,
        clearImageCache: true,
      );
      expect(LocalMediaProxyRelayCache.entryCount, 0);
      expect(LocalMediaProxyRelayCache.totalBytes, 0);
      expect(WarmPlayerSlot.instance.hasWarmSlot, isFalse);
    });

    test('WarmPlayerSlot 在移动端跳过退出后的后台闲置预热', () async {
      var created = 0;
      WarmPlayerSlot.instance.debugIsMobileOverride = true;
      WarmPlayerSlot.instance.debugFactoryOverride = () {
        created++;
        throw StateError('mobile should not auto warm up');
      };
      addTearDown(() {
        WarmPlayerSlot.instance.debugIsMobileOverride = null;
        WarmPlayerSlot.instance.debugFactoryOverride = null;
        WarmPlayerSlot.instance.clear();
      });

      WarmPlayerSlot.instance.scheduleWarmUp(delay: Duration.zero);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(created, 0);
      expect(WarmPlayerSlot.instance.hasWarmSlot, isFalse);
    });

    test('CencRangeProxyService 暴露合理平台自适应内存上限', () {
      expect(CencRangeProxyService.maxSessionEntries, inInclusiveRange(2, 6));
      expect(CencRangeProxyService.maxFallbackPayloadBytes, inInclusiveRange(24 * 1024 * 1024, 64 * 1024 * 1024));
      expect(CencRangeProxyService.sharedBlockCacheMaxBytes, inInclusiveRange(8 * 1024 * 1024, 24 * 1024 * 1024));
    });
  });
}
