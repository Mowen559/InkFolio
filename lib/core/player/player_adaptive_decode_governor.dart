import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../database/app_database.dart';
import 'player_lifecycle_guard.dart';

/// 自适应渲染与解码降载档位（按升序逐级无感介入，保障流畅度与音画同步）
enum AdaptiveLoadTier {
  /// 标准轻量档：关闭逐帧 HDR 峰亮重算，使用 bilinear 缩放
  tier0,

  /// 零画质损失极限渲染降载：关闭 dithering、去色带与高开销缩放/色调映射
  tier1,

  /// 优雅降帧保同步：跳过非参考 B 帧（vd-lavc-skipframe=nonref），稳住 30fps 与 100% 音画对齐
  tier2;

  String get displayLabel => switch (this) {
        AdaptiveLoadTier.tier0 => '标准',
        AdaptiveLoadTier.tier1 => '轻载渲染 (L1)',
        AdaptiveLoadTier.tier2 => '跳非参考帧保同步 (L2)',
      };

  Map<String, String> toMpvProperties() => switch (this) {
        AdaptiveLoadTier.tier0 => const {
            'hdr-compute-peak': 'no',
            'scale': 'bilinear',
            'cscale': 'bilinear',
            'dscale': 'bilinear',
            'vd-lavc-skipframe': 'default',
            'vd-lavc-skiploopfilter': 'default',
          },
        AdaptiveLoadTier.tier1 => const {
            'hdr-compute-peak': 'no',
            'scale': 'bilinear',
            'cscale': 'bilinear',
            'dscale': 'bilinear',
            'tone-mapping': 'clip',
            'dither-depth': 'no',
            'correct-downscaling': 'no',
            'linear-downscaling': 'no',
            'sigmoid-upscaling': 'no',
            'deband': 'no',
            'glsl-shaders': '',
            'vd-lavc-skipframe': 'default',
            'vd-lavc-skiploopfilter': 'default',
          },
        AdaptiveLoadTier.tier2 => const {
            'hdr-compute-peak': 'no',
            'scale': 'bilinear',
            'cscale': 'bilinear',
            'dscale': 'bilinear',
            'tone-mapping': 'clip',
            'dither-depth': 'no',
            'correct-downscaling': 'no',
            'linear-downscaling': 'no',
            'sigmoid-upscaling': 'no',
            'deband': 'no',
            'glsl-shaders': '',
            'vd-lavc-skipframe': 'nonref',
            'vd-lavc-skiploopfilter': 'nonref',
          },
      };
}

/// 单个 Player 实例的自适应监控状态
class _GovernorSession {
  Timer? timer;
  bool isAutoMode = true;
  AdaptiveLoadTier tier = AdaptiveLoadTier.tier0;
  String? profileKey;
  int? lastVoDrops;
  int? lastDecDrops;
  DateTime? lastSampleAt;
  DateTime? lastEscalatedAt;
  int badStreak = 0;
  int healthyStreak = 0;
  bool persisted = false;
  bool preAppliedForCurrentMedia = false;
  int openEpoch = 0;
  bool detached = false;

  void resetForNewMedia() {
    tier = AdaptiveLoadTier.tier0;
    profileKey = null;
    lastVoDrops = null;
    lastDecDrops = null;
    lastSampleAt = null;
    lastEscalatedAt = null;
    badStreak = 0;
    healthyStreak = 0;
    persisted = false;
    preAppliedForCurrentMedia = false;
  }
}

/// 无感智能自适应播放治理器：
/// - 正常流畅时零介入、零弹窗、零中断；
/// - 连续 2 个 5s 窗口持续高丢帧时，静默逐级升档（L1 轻载渲染 → L2 跳非参考帧保音画同步）；
/// - 稳定运行后按「平台|编码|分辨率|帧率」记忆最优档位，下次同规格片源第 0 秒直接生效。
class PlayerAdaptiveDecodeGovernor {
  PlayerAdaptiveDecodeGovernor._();
  static final PlayerAdaptiveDecodeGovernor instance = PlayerAdaptiveDecodeGovernor._();

  static const String storageKey = 'playback_hw_profile_v1';
  static const int maxProfiles = 32;
  static const Duration pollInterval = Duration(seconds: 3);
  static const Duration escalationCooldown = Duration(seconds: 6);

  final Map<int, _GovernorSession> _sessions = {};
  final Map<String, AdaptiveLoadTier> _profileCache = {};
  bool _cacheLoaded = false;

  /// 构建紧凑规格指纹（如 `win|hevc|4k|60`、`android|hevc|4k|60`、`apple|h264|1080p|30`）
  static String buildProfileKey({
    String? platform,
    required String codec,
    required int width,
    required int height,
    required double fps,
  }) {
    final plat = platform ?? _currentPlatformTag();
    final normCodec = codec.trim().toLowerCase().split(RegExp(r'[\s(]')).first;
    final safeCodec = normCodec.isEmpty ? 'unknown' : normCodec;
    final resTier = (width >= 3840 || height >= 1600)
        ? '4k'
        : (width >= 1920 || height >= 900)
            ? '1080p'
            : 'sd';
    final fpsTier = fps >= 50 ? '60' : '30';
    return '$plat|$safeCodec|$resTier|$fpsTier';
  }

  static String _currentPlatformTag() {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'win';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS || Platform.isMacOS) return 'apple';
    return 'other';
  }

  /// 纯函数：判断当前采样窗口是否异常过载（丢帧率 > 15% 或 60fps 源实际帧率 < 72%）
  static bool isOverloadedWindow({
    required double windowSec,
    required int deltaVoDrops,
    required int deltaDecDrops,
    required double targetFps,
    required double actualFps,
  }) {
    if (windowSec < 2.5) return false;
    final totalDrops = (deltaVoDrops < 0 ? 0 : deltaVoDrops) + (deltaDecDrops < 0 ? 0 : deltaDecDrops);
    final safeTarget = targetFps >= 20 ? targetFps : 30.0;
    final expectedFrames = safeTarget * windowSec;
    if (totalDrops >= 15 && totalDrops / expectedFrames >= 0.15) return true;
    if (safeTarget >= 50 && actualFps > 0 && actualFps < safeTarget * 0.72) return true;
    return false;
  }

  /// 纯函数：计算下一个自适应档位（未达上限且距上次升档超冷却期时升 1 档）
  static AdaptiveLoadTier? evaluateNextTier({
    required AdaptiveLoadTier current,
    required int badStreak,
    required DateTime now,
    DateTime? lastEscalatedAt,
  }) {
    if (badStreak < 2) return null;
    if (current == AdaptiveLoadTier.tier2) return null;
    if (lastEscalatedAt != null && now.difference(lastEscalatedAt) < escalationCooldown) {
      return null;
    }
    return current == AdaptiveLoadTier.tier0 ? AdaptiveLoadTier.tier1 : AdaptiveLoadTier.tier2;
  }

  AdaptiveLoadTier activeTierFor(Player player) =>
      _sessions[identityHashCode(player)]?.tier ?? AdaptiveLoadTier.tier0;

  String? activeProfileKeyFor(Player player) =>
      _sessions[identityHashCode(player)]?.profileKey;

  Future<void> _ensureCacheLoaded() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final idx = int.tryParse('${entry.value}');
        if (idx != null && idx >= 0 && idx < AdaptiveLoadTier.values.length) {
          _profileCache['${entry.key}'] = AdaptiveLoadTier.values[idx];
        }
      }
    } catch (_) {}
  }

  Future<void> _saveProfile(String key, AdaptiveLoadTier tier) async {
    if (tier == AdaptiveLoadTier.tier0) {
      _profileCache.remove(key);
    } else {
      _profileCache.remove(key);
      _profileCache[key] = tier;
      while (_profileCache.length > maxProfiles) {
        _profileCache.remove(_profileCache.keys.first);
      }
    }
    try {
      final encoded = jsonEncode({for (final e in _profileCache.entries) e.key: e.value.index});
      await AppDatabase.instance.putVar(storageKey, encoded);
    } catch (_) {}
  }

  @visibleForTesting
  void seedProfileForTest(String key, AdaptiveLoadTier tier) {
    _cacheLoaded = true;
    _profileCache[key] = tier;
  }

  @visibleForTesting
  void clearProfilesForTest() {
    _cacheLoaded = true;
    _profileCache.clear();
  }

  Future<void> _applyTier(Player player, AdaptiveLoadTier tier) async {
    if (isPlayerDisposed(player)) return;
    final platform = player.platform as dynamic;
    for (final entry in tier.toMpvProperties().entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
  }

  /// 媒体打开时调用：复位上一集跳帧状态，并在智能模式下启动静默 5s 监控
  Future<void> onMediaOpened(Player player, {required bool isAutoMode}) async {
    final key = identityHashCode(player);
    final session = _sessions.putIfAbsent(key, _GovernorSession.new);
    final myEpoch = ++session.openEpoch;
    session.detached = false;
    session.timer?.cancel();
    session.timer = null;
    session.resetForNewMedia();
    session.isAutoMode = isAutoMode;

    await _ensureCacheLoaded();
    if (session.detached || session.openEpoch != myEpoch || !identical(_sessions[key], session) || isPlayerDisposed(player)) {
      return;
    }

    // 无论是否自动模式，切换新源先复位非参考帧跳帧标记，避免污染低规格片源
    await _applyTier(player, AdaptiveLoadTier.tier0);
    if (!isAutoMode || session.detached || session.openEpoch != myEpoch || !identical(_sessions[key], session) || isPlayerDisposed(player)) {
      return;
    }

    session.timer?.cancel();
    session.timer = Timer.periodic(pollInterval, (_) => unawaited(_tick(player, session)));
  }

  void detach(Player player) {
    final session = _sessions.remove(identityHashCode(player));
    session?.detached = true;
    session?.timer?.cancel();
  }

  Future<void> _tick(Player player, _GovernorSession session) async {
    if (!session.isAutoMode || isPlayerDisposed(player)) {
      session.timer?.cancel();
      return;
    }
    if (!player.state.playing || player.state.buffering) {
      session.lastSampleAt = null;
      return;
    }
    final platform = player.platform as dynamic;
    Future<String> prop(String name) async {
      try {
        final v = await platform.getProperty(name);
        return v?.toString().trim() ?? '';
      } catch (_) {
        return '';
      }
    }

    final vals = await Future.wait([
      prop('video-codec'),
      prop('container-fps'),
      prop('estimated-vf-fps'),
      prop('frame-drop-count'),
      prop('decoder-frame-drop-count'),
    ]);
    if (isPlayerDisposed(player)) return;

    final width = player.state.width ?? 0;
    final height = player.state.height ?? 0;
    final targetFps = double.tryParse(vals[1]) ?? 30.0;
    final actualFps = double.tryParse(vals[2]) ?? 0.0;
    final voDrops = int.tryParse(vals[3]) ?? 0;
    final decDrops = int.tryParse(vals[4]) ?? 0;
    final now = DateTime.now();

    if (width > 0 && height > 0 && !session.preAppliedForCurrentMedia) {
      final pKey = buildProfileKey(codec: vals[0], width: width, height: height, fps: targetFps);
      session.profileKey = pKey;
      session.preAppliedForCurrentMedia = true;
      final cached = _profileCache[pKey];
      if (cached != null && cached.index > session.tier.index) {
        session.tier = cached;
        session.lastEscalatedAt = now;
        await _applyTier(player, cached);
        debugPrint('[AdaptiveGovernor] 命中记忆档位 $pKey -> ${cached.displayLabel}');
        return;
      }
    }

    if (session.lastSampleAt == null || session.lastVoDrops == null || session.lastDecDrops == null) {
      session.lastSampleAt = now;
      session.lastVoDrops = voDrops;
      session.lastDecDrops = decDrops;
      return;
    }

    final windowSec = now.difference(session.lastSampleAt!).inMilliseconds / 1000.0;
    final dVo = voDrops - session.lastVoDrops!;
    final dDec = decDrops - session.lastDecDrops!;
    session.lastSampleAt = now;
    session.lastVoDrops = voDrops;
    session.lastDecDrops = decDrops;

    final overloaded = isOverloadedWindow(
      windowSec: windowSec,
      deltaVoDrops: dVo,
      deltaDecDrops: dDec,
      targetFps: targetFps,
      actualFps: actualFps,
    );

    if (overloaded) {
      session.badStreak++;
      session.healthyStreak = 0;
      final next = evaluateNextTier(
        current: session.tier,
        badStreak: session.badStreak,
        now: now,
        lastEscalatedAt: session.lastEscalatedAt,
      );
      if (next != null) {
        session.tier = next;
        session.badStreak = 0;
        session.lastEscalatedAt = now;
        session.persisted = false;
        await _applyTier(player, next);
        if (session.profileKey != null) {
          await _saveProfile(session.profileKey!, next);
          session.persisted = true;
        }
        debugPrint('[AdaptiveGovernor] 静默降载 ${session.profileKey ?? ""} -> ${next.displayLabel}');
      }
    } else {
      session.badStreak = 0;
      session.healthyStreak++;
      if (!session.persisted && session.tier != AdaptiveLoadTier.tier0 && session.healthyStreak >= 2 && session.profileKey != null) {
        await _saveProfile(session.profileKey!, session.tier);
        session.persisted = true;
      }
    }
  }
}
