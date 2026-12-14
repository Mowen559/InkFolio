import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../database/app_database.dart';
import 'models/audio_sound_effect_config.dart';

/// 移动端 / TV 端音频声音调节器服务（10 段均衡器 / 音调）
class AudioSoundEffectService extends ChangeNotifier {
  static final AudioSoundEffectService instance = AudioSoundEffectService._();
  AudioSoundEffectService._();

  static const String _prefsKey = 'deepcloud_music_sound_effects_v1';

  AudioSoundEffectConfig _config = const AudioSoundEffectConfig();
  Player? _boundPlayer;
  double _basePlaybackRate = 1.0;
  bool _loaded = false;
  Timer? _applyDebounceTimer;
  DateTime? _guardWindowUntil;
  String? _lastAppliedAf;
  String? _lastAppliedPitchCorr;
  double? _lastAppliedRate;

  @visibleForTesting
  Future<void> Function(String property, String value)? debugSetPropertyOverride;
  @visibleForTesting
  Future<void> Function(double rate)? debugSetRateOverride;

  AudioSoundEffectConfig get config => _config;
  double get basePlaybackRate => _basePlaybackRate;
  double get effectivePlaybackRate => _basePlaybackRate;
  double get tempoCompensateScale =>
      resolveRateAndPitchCorrection(playbackRate: _basePlaybackRate, pitchRate: _config.pitchRate)
          .tempoCompensateScale;
  bool get isInGuardWindow => _guardWindowUntil != null && DateTime.now().isBefore(_guardWindowUntil!);

  /// 统一计算 libmpv 实际播放速率、音高修正开关与 `scaletempo` 音速补偿倍率：
  /// 变调时关闭自动音高校正并将 `setRate` 设为目标音调，同时通过 `scaletempo=scale=(playback/pitch):speed=none`
  /// 将实际听感音速补偿回目标 `playbackRate`，防止变调连带加速或减速。
  static ({double rate, bool pitchCorrection, double tempoCompensateScale}) resolveRateAndPitchCorrection({
    required double playbackRate,
    required double pitchRate,
  }) {
    final safePlayback = playbackRate.isFinite ? playbackRate.clamp(0.25, 3.0) : 1.0;
    final safePitch = pitchRate.isFinite ? pitchRate.clamp(kMusicPitchMin, kMusicPitchMax) : 1.0;
    final isDefaultPitch = (safePitch - 1.0).abs() < 0.005;
    final targetRate = isDefaultPitch ? safePlayback : safePitch;
    final compScale = isDefaultPitch ? 1.0 : (safePlayback / safePitch).clamp(0.25, 4.0);
    return (
      rate: (targetRate * 100).round() / 100,
      pitchCorrection: isDefaultPitch,
      tempoCompensateScale: (compScale * 1000).round() / 1000,
    );
  }

  bool shouldIgnorePlaybackError(String err) {
    if (!isInGuardWindow) return false;
    final lower = err.toLowerCase();
    return lower.contains('filter') ||
        lower.contains('lavfi') ||
        lower.contains('scaletempo') ||
        lower.contains('pitch') ||
        lower.contains('option af') ||
        lower.contains('audio');
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await AppDatabase.instance.getVar(_prefsKey);
      _config = AudioSoundEffectConfig.decode(raw);
      notifyListeners();
      await applyToPlayer(_boundPlayer);
    } catch (e) {
      debugPrint('[AudioSoundEffectService] 读取配置失败: $e');
    }
  }

  void bindPlayer(Player? player, {double? basePlaybackRate}) {
    if (basePlaybackRate != null && basePlaybackRate.isFinite) {
      _basePlaybackRate = (basePlaybackRate.clamp(0.25, 3.0) * 100).round() / 100;
    }
    if (!identical(_boundPlayer, player)) {
      _lastAppliedAf = null;
      _lastAppliedPitchCorr = null;
      _lastAppliedRate = null;
    }
    _boundPlayer = player;
    if (_loaded) {
      unawaited(applyToPlayer(_boundPlayer, force: true));
    } else {
      unawaited(ensureLoaded());
    }
  }

  /// 由 AudioService 统一透传当前播放倍速，避免与音调调节器互相踩覆
  Future<void> setBasePlaybackRate(double rate) async {
    final safe = rate.isFinite ? (rate.clamp(0.25, 3.0) * 100).round() / 100 : 1.0;
    _basePlaybackRate = safe;
    notifyListeners();
    await applyToPlayer(_boundPlayer);
  }

  Future<void> applyToPlayer(
    Player? player, {
    bool force = false,
    double? basePlaybackRate,
  }) async {
    if (basePlaybackRate != null && basePlaybackRate.isFinite) {
      _basePlaybackRate = (basePlaybackRate.clamp(0.25, 3.0) * 100).round() / 100;
    }
    if (player == null && debugSetPropertyOverride == null && debugSetRateOverride == null) {
      return;
    }
    final resolved = resolveRateAndPitchCorrection(
      playbackRate: _basePlaybackRate,
      pitchRate: _config.pitchRate,
    );
    if (!force &&
        !_config.hasAnyActive &&
        (resolved.rate - 1.0).abs() < 0.005 &&
        _lastAppliedAf == null &&
        _lastAppliedPitchCorr == null &&
        _lastAppliedRate == null) {
      return;
    }
    _guardWindowUntil = DateTime.now().add(const Duration(milliseconds: 1200));
    try {
      Future<void> writeProp(String key, String value) async {
        final override = debugSetPropertyOverride;
        if (override != null) {
          await override(key, value);
          return;
        }
        await (player!.platform as dynamic).setProperty(key, value);
      }

      Future<void> writeRate(double rate) async {
        final override = debugSetRateOverride;
        if (override != null) {
          await override(rate);
          return;
        }
        await player!.setRate(rate);
      }

      final af = _config.buildLibmpvAfFilter(playbackRate: _basePlaybackRate);
      if (force || af != _lastAppliedAf) {
        await writeProp('af', af);
        _lastAppliedAf = af;
      }

      final needPitchProperty = !resolved.pitchCorrection ||
          _lastAppliedPitchCorr != null ||
          (resolved.rate - 1.0).abs() >= 0.005;
      if (needPitchProperty) {
        final pitchCorr = resolved.pitchCorrection ? 'yes' : 'no';
        if (force || pitchCorr != _lastAppliedPitchCorr) {
          await writeProp('audio-pitch-correction', pitchCorr);
          _lastAppliedPitchCorr = pitchCorr;
        }
      }
      final needRateApply = force ||
          _lastAppliedRate != null ||
          (resolved.rate - 1.0).abs() >= 0.005;
      if (needRateApply &&
          (force || _lastAppliedRate == null || (resolved.rate - _lastAppliedRate!).abs() >= 0.005)) {
        await writeRate(resolved.rate);
        _lastAppliedRate = resolved.rate;
      }
    } catch (e) {
      debugPrint('[AudioSoundEffectService] 应用音效滤镜失败: $e');
    }
  }

  @visibleForTesting
  void resetForTest() {
    _applyDebounceTimer?.cancel();
    _config = const AudioSoundEffectConfig();
    _basePlaybackRate = 1.0;
    _lastAppliedAf = null;
    _lastAppliedPitchCorr = null;
    _lastAppliedRate = null;
    debugSetPropertyOverride = null;
    debugSetRateOverride = null;
  }

  void _updateConfig(AudioSoundEffectConfig next, {bool resetRateIfDefault = false}) {
    _config = next;
    _guardWindowUntil = DateTime.now().add(const Duration(milliseconds: 1200));
    notifyListeners();
    unawaited(_persist());
    _applyDebounceTimer?.cancel();
    _applyDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      unawaited(applyToPlayer(_boundPlayer));
    });
  }

  Future<void> _persist() async {
    try {
      await AppDatabase.instance.putVar(_prefsKey, _config.encode());
    } catch (_) {}
  }

  void setEqBand(int index, double gain) {
    if (index < 0 || index >= kMusicEqFrequencies.length) return;
    final next = List<double>.from(AudioSoundEffectConfig.normalizeBands(_config.eqBands));
    next[index] = (gain.clamp(kMusicEqMinDb, kMusicEqMaxDb) * 10).round() / 10;
    _updateConfig(_config.copyWith(clearPreset: true, eqBands: next));
  }

  void applyPreset(String presetId) {
    for (final preset in kMusicEqPresets) {
      if (preset.id == presetId) {
        _updateConfig(_config.copyWith(
          activePresetId: preset.id,
          eqBands: List<double>.from(preset.gains),
        ));
        return;
      }
    }
  }

  void resetEq() {
    _updateConfig(_config.copyWith(
      clearPreset: true,
      eqBands: List<double>.filled(kMusicEqFrequencies.length, 0.0),
    ));
  }

  void setPitchRate(double rate) {
    final safe = (rate.clamp(kMusicPitchMin, kMusicPitchMax) * 100).round() / 100;
    _updateConfig(_config.copyWith(pitchRate: safe), resetRateIfDefault: true);
  }

  void resetPitch() {
    _updateConfig(_config.copyWith(pitchRate: 1.0), resetRateIfDefault: true);
  }

  void resetAll() {
    _updateConfig(const AudioSoundEffectConfig(), resetRateIfDefault: true);
  }
}
