import 'dart:io';
import 'package:flutter/foundation.dart';
import '../config/app_settings.dart';
import '../device/device_profile.dart';

/// 解码模式候选描述
class HwdecModeOption {
  final String mode;
  final String label;
  const HwdecModeOption(this.mode, this.label);
}

/// TV 端与 Android 电视盒子音画同步与解码稳态参数构造器
///
/// 解决以下全端与 TV 端音画不同步/4K60 掉帧根因：
/// 1. `cache-pause-initial=no` + 极小探测窗口导致 TV 首帧尚未对齐音频基准时钟即抢先渲染；
/// 2. MediaCodec Surface 零拷贝直通在某些 TV SoC 上产生可变渲染延迟；TV 默认改用 `mediacodec-copy` 并收紧 `mc/autosync` 步进；
/// 3. 常速默认使用 `framedrop=vo`（仅显示层丢帧），避免解码层丢弃 H.265/4K60 参考帧引发连环卡顿；
/// 4. 软解兜底按 CPU 核数动态放开解码线程（移动端钳制 `[4, 6]`，桌面端 `0` 自动全核），纯硬解维持 `#1041` 省电限幅。
class PlayerTvSyncHelper {
  PlayerTvSyncHelper._();

  static bool isCurrentDeviceTv() {
    if (DeviceProfile.overrideMode == FormFactorOverride.tv) return true;
    if (DeviceProfile.overrideMode != FormFactorOverride.auto) return false;
    return DeviceProfile.nativeCapabilities?.isTvHardware ?? false;
  }

  /// 计算软解/手动软解场景下的安全线程数（桌面端 `0`=自动全核，移动端按核数钳制 `[4, 6]`）
  static String resolveSoftwareDecodeThreads({
    required bool isMobile,
    int? cpuCountOverride,
  }) {
    if (!isMobile) return '0';
    int cores;
    try {
      cores = cpuCountOverride ?? (kIsWeb ? 4 : Platform.numberOfProcessors);
    } catch (_) {
      cores = 4;
    }
    final target = (cores - 2).clamp(4, 6);
    return '$target';
  }

  /// 生成分平台解码模式选项清单
  static List<HwdecModeOption> buildHwdecOptions({
    required bool isTv,
    bool? isWindows,
    bool? isApple,
  }) {
    final win = isWindows ?? (!kIsWeb && Platform.isWindows);
    final apple = isApple ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));
    if (win) {
      return const [
        HwdecModeOption('auto', '智能自适应(推荐)'),
        HwdecModeOption('d3d11va', 'D3D11 直通硬解'),
        HwdecModeOption('d3d11va-copy', 'D3D11 兼容硬解'),
        HwdecModeOption('auto-copy', '通用拷贝硬解'),
        HwdecModeOption('no', '兼容软解'),
      ];
    }
    if (apple) {
      return const [
        HwdecModeOption('auto', '智能自适应(推荐)'),
        HwdecModeOption('videotoolbox', 'VideoToolbox 直通'),
        HwdecModeOption('videotoolbox-copy', 'VideoToolbox 兼容'),
        HwdecModeOption('no', '兼容软解'),
      ];
    }
    return [
      HwdecModeOption('auto', isTv ? '智能自适应(推荐)' : '智能自适应(推荐)'),
      const HwdecModeOption('mediacodec', '直通硬解(零拷贝)'),
      const HwdecModeOption('mediacodec-copy', '稳态拷贝硬解'),
      const HwdecModeOption('auto-copy', '兼容硬解'),
      const HwdecModeOption('no', '兼容软解'),
    ];
  }

  static String decodeModeLabel(
    String mode, {
    required bool isTv,
    bool? isWindows,
    bool? isApple,
  }) {
    final norm = mode.trim().toLowerCase();
    for (final opt in buildHwdecOptions(isTv: isTv, isWindows: isWindows, isApple: isApple)) {
      if (opt.mode == norm) return opt.label;
    }
    return norm == 'no' ? '兼容软解' : '自动';
  }

  static String resolveEffectiveHwdec({
    required bool isTv,
    String preferredMode = 'auto',
    bool? isWindows,
  }) {
    final norm = preferredMode.trim().toLowerCase();
    if (norm == 'no' || norm == 'sw') return 'no';
    if (norm == 'mediacodec' ||
        norm == 'mediacodec-copy' ||
        norm == 'd3d11va' ||
        norm == 'd3d11va-copy' ||
        norm == 'videotoolbox' ||
        norm == 'videotoolbox-copy' ||
        norm == 'auto-copy' ||
        norm == 'auto-safe') {
      return norm;
    }
    if (isTv) return 'mediacodec-copy';
    final win = isWindows ?? (!kIsWeb && Platform.isWindows);
    return win ? 'd3d11va,d3d11va-copy,auto-safe' : 'auto-safe';
  }

  static Map<String, String> buildStreamingSyncOverrides({
    required bool isTv,
    String? tvHwdecMode,
    bool? isWindows,
  }) {
    final hwdec = resolveEffectiveHwdec(
      isTv: isTv,
      preferredMode: tvHwdecMode ?? AppSettings.instance.tvHwdecMode,
      isWindows: isWindows,
    );
    const lightweightRenderDefaults = <String, String>{
      'hdr-compute-peak': 'no',
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
    };
    if (!isTv) {
      return <String, String>{
        'hwdec': hwdec,
        'cache-pause-initial': 'no',
        'cache-pause-wait': '1.0',
        'demuxer-lavf-probesize': '1048576',
        'demuxer-lavf-analyzeduration': '1.2',
        ...lightweightRenderDefaults,
      };
    }
    return <String, String>{
      'hwdec': hwdec,
      'cache-pause-initial': 'yes',
      'cache-pause-wait': '1.2',
      'demuxer-lavf-probesize': '524288',
      'demuxer-lavf-analyzeduration': '0.8',
      ...lightweightRenderDefaults,
    };
  }

  static Map<String, String> buildAvSyncProperties({
    required bool isTv,
    double rate = 1.0,
    double? audioDelaySeconds,
  }) {
    final safeRate = (rate.isFinite && rate > 0) ? rate : 1.0;
    const framedropMode = 'vo';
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
