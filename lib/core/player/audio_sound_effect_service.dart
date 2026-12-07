import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../database/app_database.dart';
import 'models/audio_sound_effect_config.dart';

/// 移动端 / TV 端音频声音调节器服务（10 段均衡器 / 环境混响 / 音调 / 3D 环绕）
class AudioSoundEffectService extends ChangeNotifier {
  static final AudioSoundEffectService instance = AudioSoundEffectService._();
  AudioSoundEffectService._();

  static const String _prefsKey = 'deepcloud_music_sound_effects_v1';

  AudioSoundEffectConfig _config = const AudioSoundEffectConfig();
  Player? _boundPlayer;
  bool _loaded = false;
  Timer? _applyDebounceTimer;
  DateTime? _guardWindowUntil;
  String? _lastAppliedAf;
  String? _lastAppliedPitchCorr;
  double? _lastAppliedRate;

  AudioSoundEffectConfig get config => _config;
  bool get isInGuardWindow => _guardWindowUntil != null && DateTime.now().isBefore(_guardWindowUntil!);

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

  void bindPlayer(Player? player) {
    if (!identical(_boundPlayer, player)) {
      _lastAppliedAf = null;
      _lastAppliedPitchCorr = null;
      _lastAppliedRate = null;
    }
    _boundPlayer = player;
    unawaited(ensureLoaded());
  }

  Future<void> applyToPlayer(Player? player, {bool force = false}) async {
    if (player == null) return;
    if (!_config.hasAnyActive && _lastAppliedAf == null && _lastAppliedPitchCorr == null && _lastAppliedRate == null) {
      return;
    }
    _guardWindowUntil = DateTime.now().add(const Duration(milliseconds: 1200));
    try {
      final platform = player.platform as dynamic;
      final af = _config.buildLibmpvAfFilter();
      if (force || af != _lastAppliedAf) {
        await platform.setProperty('af', af);
        _lastAppliedAf = af;
      }

      final isDefaultPitch = (_config.pitchRate - 1.0).abs() < 0.005;
      if (!isDefaultPitch || _lastAppliedPitchCorr == 'no') {
        final pitchCorr = isDefaultPitch ? 'yes' : 'no';
        if (force || pitchCorr != _lastAppliedPitchCorr) {
          await platform.setProperty('audio-pitch-correction', pitchCorr);
          _lastAppliedPitchCorr = pitchCorr;
        }
        final targetRate = isDefaultPitch ? 1.0 : _config.pitchRate;
        if (force || _lastAppliedRate == null || (targetRate - _lastAppliedRate!).abs() >= 0.005) {
          await player.setRate(targetRate);
          _lastAppliedRate = targetRate;
        }
      }
    } catch (e) {
      debugPrint('[AudioSoundEffectService] 应用音效滤镜失败: $e');
    }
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

  void toggleReverb(String reverbId) {
    if (_config.reverbId == reverbId) {
      _updateConfig(_config.copyWith(clearReverb: true));
    } else {
      _updateConfig(_config.copyWith(reverbId: reverbId));
    }
  }

  void setPitchRate(double rate) {
    final safe = (rate.clamp(kMusicPitchMin, kMusicPitchMax) * 100).round() / 100;
    _updateConfig(_config.copyWith(pitchRate: safe), resetRateIfDefault: true);
  }

  void resetPitch() {
    _updateConfig(_config.copyWith(pitchRate: 1.0), resetRateIfDefault: true);
  }

  void setPannerEnabled(bool enabled) {
    _updateConfig(_config.copyWith(pannerEnabled: enabled));
  }

  void setPannerRadius(int radius) {
    _updateConfig(_config.copyWith(pannerRadius: radius.clamp(1, 30)));
  }

  void resetAll() {
    _updateConfig(const AudioSoundEffectConfig(), resetRateIfDefault: true);
  }
}
