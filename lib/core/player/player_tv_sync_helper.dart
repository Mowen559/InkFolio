import '../config/app_settings.dart';
import '../device/device_profile.dart';

/// TV 端与 Android 电视盒子音画同步与解码稳态参数构造器
///
/// 解决以下 TV 端音画不同步根因：
/// 1. `cache-pause-initial=no` + 极小探测窗口导致视频首帧尚未对齐音频基准时钟即抢先渲染；
/// 2. MediaCodec Surface 零拷贝直通在某些 TV SoC 上产生可变渲染延迟；默认改用 `mediacodec-copy` 并收紧 `mc/autosync` 步进；
/// 3. 支持遥控器快捷调节并持久化 `audio-delay` 微调偏移量（-2000ms ~ +2000ms）。
class PlayerTvSyncHelper {
  PlayerTvSyncHelper._();

  static bool isCurrentDeviceTv() {
    if (DeviceProfile.overrideMode == FormFactorOverride.tv) return true;
    if (DeviceProfile.overrideMode != FormFactorOverride.auto) return false;
    return DeviceProfile.nativeCapabilities?.isTvHardware ?? false;
  }

  static String resolveEffectiveHwdec({
    required bool isTv,
    String preferredMode = 'auto',
  }) {
    final norm = preferredMode.trim().toLowerCase();
    if (norm == 'no' || norm == 'sw') return 'no';
    if (norm == 'mediacodec') return 'mediacodec';
    if (norm == 'mediacodec-copy') return 'mediacodec-copy';
    if (norm == 'auto-copy') return 'auto-copy';
    if (norm == 'auto-safe') return 'auto-safe';
    return isTv ? 'mediacodec-copy' : 'auto-safe';
  }

  static Map<String, String> buildStreamingSyncOverrides({
    required bool isTv,
    String? tvHwdecMode,
  }) {
    final hwdec = resolveEffectiveHwdec(
      isTv: isTv,
      preferredMode: tvHwdecMode ?? AppSettings.instance.tvHwdecMode,
    );
    if (!isTv) {
      return <String, String>{
        'hwdec': hwdec,
        'cache-pause-initial': 'no',
        'cache-pause-wait': '1.0',
        'demuxer-lavf-probesize': '1048576',
        'demuxer-lavf-analyzeduration': '1.2',
      };
    }
    return <String, String>{
      'hwdec': hwdec,
      'cache-pause-initial': 'yes',
      'cache-pause-wait': '1.2',
      'demuxer-lavf-probesize': '524288',
      'demuxer-lavf-analyzeduration': '0.8',
    };
  }

  static Map<String, String> buildAvSyncProperties({
    required bool isTv,
    double rate = 1.0,
    double? audioDelaySeconds,
  }) {
    final safeRate = (rate.isFinite && rate > 0) ? rate : 1.0;
    const framedropMode = 'decoder+vo';
    final delay = (audioDelaySeconds ?? AppSettings.instance.playerAudioDelaySeconds).clamp(-2.0, 2.0);
    return <String, String>{
      'video-sync': 'audio',
      'autosync': isTv ? '10' : '30',
      'framedrop': framedropMode,
      'hr-seek': 'yes',
      'hr-seek-framedrop': 'yes',
      'audio-pitch-correction': 'yes',
      'mc': isTv ? '0.05' : '0.2',
      'audio-delay': delay.toStringAsFixed(2),
      'speed': safeRate.toStringAsFixed(2),
    };
  }
}
