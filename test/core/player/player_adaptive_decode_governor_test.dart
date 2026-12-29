import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/player_adaptive_decode_governor.dart';

void main() {
  group('PlayerAdaptiveDecodeGovernor 纯状态机与分规格记忆测试', () {
    test('buildProfileKey 正确归一化宽屏 4K60 与 1080P30 编码规格', () {
      expect(
        PlayerAdaptiveDecodeGovernor.buildProfileKey(
          platform: 'win',
          codec: 'hevc ((null))',
          width: 3840,
          height: 1634,
          fps: 60.0,
        ),
        'win|hevc|4k|60',
      );
      expect(
        PlayerAdaptiveDecodeGovernor.buildProfileKey(
          platform: 'android',
          codec: 'h264',
          width: 1920,
          height: 1080,
          fps: 29.97,
        ),
        'android|h264|1080p|30',
      );
      expect(
        PlayerAdaptiveDecodeGovernor.buildProfileKey(
          platform: 'apple',
          codec: '',
          width: 1280,
          height: 720,
          fps: 24.0,
        ),
        'apple|unknown|sd|30',
      );
    });

    test('isOverloadedWindow 精准识别高丢帧与 60fps 低输出帧率并过滤短窗口', () {
      // 短窗口忽略
      expect(
        PlayerAdaptiveDecodeGovernor.isOverloadedWindow(
          windowSec: 2.0,
          deltaVoDrops: 50,
          deltaDecDrops: 20,
          targetFps: 60,
          actualFps: 30,
        ),
        isFalse,
      );
      // 真实截图场景：5s 内丢帧远超 15% 且输出 37.9fps < 60*0.72=43.2
      expect(
        PlayerAdaptiveDecodeGovernor.isOverloadedWindow(
          windowSec: 5.0,
          deltaVoDrops: 45,
          deltaDecDrops: 35,
          targetFps: 60,
          actualFps: 37.9,
        ),
        isTrue,
      );
      // 流畅播放不误判
      expect(
        PlayerAdaptiveDecodeGovernor.isOverloadedWindow(
          windowSec: 5.0,
          deltaVoDrops: 2,
          deltaDecDrops: 0,
          targetFps: 60,
          actualFps: 59.6,
        ),
        isFalse,
      );
    });

    test('evaluateNextTier 严格遵守连续 2 个坏窗口与 6s 冷却防震荡', () {
      final t0 = DateTime(2026, 12, 26, 22, 30, 0);
      // 单次坏窗口不升档
      expect(
        PlayerAdaptiveDecodeGovernor.evaluateNextTier(
          current: AdaptiveLoadTier.tier0,
          badStreak: 1,
          now: t0,
        ),
        isNull,
      );
      // 连续 2 个坏窗口升至 L1
      expect(
        PlayerAdaptiveDecodeGovernor.evaluateNextTier(
          current: AdaptiveLoadTier.tier0,
          badStreak: 2,
          now: t0,
        ),
        AdaptiveLoadTier.tier1,
      );
      // 冷却期内不连跳
      expect(
        PlayerAdaptiveDecodeGovernor.evaluateNextTier(
          current: AdaptiveLoadTier.tier1,
          badStreak: 2,
          now: t0.add(const Duration(seconds: 3)),
          lastEscalatedAt: t0,
        ),
        isNull,
      );
      // 过冷却期后升至 L2（跳非参考 B 帧保音画同步）
      expect(
        PlayerAdaptiveDecodeGovernor.evaluateNextTier(
          current: AdaptiveLoadTier.tier1,
          badStreak: 2,
          now: t0.add(const Duration(seconds: 8)),
          lastEscalatedAt: t0,
        ),
        AdaptiveLoadTier.tier2,
      );
      // L2 已达上限不再继续降级
      expect(
        PlayerAdaptiveDecodeGovernor.evaluateNextTier(
          current: AdaptiveLoadTier.tier2,
          badStreak: 5,
          now: t0.add(const Duration(seconds: 30)),
          lastEscalatedAt: t0,
        ),
        isNull,
      );
    });

    test('AdaptiveLoadTier 属性映射完整且切回 tier0 复位跳帧标记', () {
      final t0 = AdaptiveLoadTier.tier0.toMpvProperties();
      expect(t0['hdr-compute-peak'], 'no');
      expect(t0['vd-lavc-skipframe'], 'default');
      expect(t0['vd-lavc-skiploopfilter'], 'default');

      final t1 = AdaptiveLoadTier.tier1.toMpvProperties();
      expect(t1['tone-mapping'], 'clip');
      expect(t1['dither-depth'], 'no');
      expect(t1['glsl-shaders'], '');
      expect(t1['vd-lavc-skipframe'], 'default');

      final t2 = AdaptiveLoadTier.tier2.toMpvProperties();
      expect(t2['glsl-shaders'], '');
      expect(t2['vd-lavc-skipframe'], 'nonref');
      expect(t2['vd-lavc-skiploopfilter'], 'nonref');
      expect(PlayerAdaptiveDecodeGovernor.pollInterval, const Duration(seconds: 3));
    });
  });
}
