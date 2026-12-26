import '../../../core/player/audio_service.dart';
import '../../../core/player/audio_sound_effect_service.dart';
import '../../../core/player/models/audio_sound_effect_config.dart';
import '../../../core/player/sleep_timer_service.dart';

/// 音频舞台插槽桥接辅助（将既有 `AudioService` / `AudioSoundEffectService` / `SleepTimerService` 能力接入 `PlayerSlotBridge`）
class AudioSlotBridgeHelper {
  double? _volumeBeforeMute;
  bool _isMuted = false;

  Future<bool> handleCommand(
    String command,
    Map<String, dynamic> payload, {
    required AudioService audio,
    required Future<bool> Function(String text) onSendDanmaku,
  }) async {
    switch (command) {
      case 'play':
        if (!audio.isPlaying) await audio.togglePlayPause();
        return true;
      case 'pause':
        if (audio.isPlaying) await audio.togglePlayPause();
        return true;
      case 'seek':
        final ms = int.tryParse('${payload['positionMs'] ?? ''}');
        if (ms == null || ms < 0) return false;
        await audio.seek(Duration(milliseconds: ms));
        return true;
      case 'seekStep':
        final delta = int.tryParse('${payload['deltaSeconds'] ?? payload['seconds'] ?? ''}');
        if (delta == null || delta == 0 || delta < -300 || delta > 300) return false;
        await audio.seekStepSeconds(delta);
        return true;
      case 'next':
        await audio.next();
        return true;
      case 'previous':
        await audio.previous();
        return true;
      case 'setSpeed':
        final rate = double.tryParse('${payload['rate'] ?? payload['speed'] ?? ''}');
        if (rate == null || rate <= 0 || rate > 4.0) return false;
        await audio.setPlaybackRate(rate);
        return true;
      case 'sendDanmaku':
        final text = '${payload['text'] ?? payload['message'] ?? ''}'.trim();
        return onSendDanmaku(text);
      default:
        return false;
    }
  }

  Map<String, dynamic> readCapabilities({required AudioService audio}) {
    final sfx = AudioSoundEffectService.instance;
    final timer = SleepTimerService.instance;
    return {
      'kind': 'audio',
      'audioMode': audio.currentAudioMode.name,
      'isLiveRadio': audio.isLiveRadio,
      'playbackRate': audio.playbackRate,
      'volume': audio.volume,
      'muted': _isMuted || audio.volume <= 0,
      'loopMode': audio.loopMode.name,
      'availableLoopModes': [for (final m in AudioLoopMode.values) m.name],
      'sleepTimerMinutes': timer.remainingMinutes,
      'stopAfterChapters': timer.stopAfterChapters,
      'eqPreset': sfx.config.activePresetId,
      'availableEqPresets': [
        for (final p in kMusicEqPresets) {'id': p.id, 'name': p.name},
      ],
      'pitchRate': sfx.config.pitchRate,
      'lyricOffsetMs': audio.lyricOffsetMs,
    };
  }

  Future<({bool ok, String message, Map<String, dynamic> applied, List<String> rejected})>
      applyConfig(
    Map<String, dynamic> patch, {
    required AudioService audio,
  }) async {
    final sfx = AudioSoundEffectService.instance;
    final timer = SleepTimerService.instance;
    final applied = <String, dynamic>{};
    final rejected = <String>[];

    double? parseDouble(dynamic raw) {
      if (raw is num) {
        final d = raw.toDouble();
        return d.isFinite ? d : null;
      }
      if (raw is String) {
        final d = double.tryParse(raw.trim());
        return (d != null && d.isFinite) ? d : null;
      }
      return null;
    }

    int? parseInt(dynamic raw) {
      if (raw is int) return raw;
      if (raw is num && raw.isFinite && raw == raw.roundToDouble()) return raw.toInt();
      if (raw is String) return int.tryParse(raw.trim());
      return null;
    }

    for (final entry in patch.entries) {
      final k = entry.key;
      final v = entry.value;
      switch (k) {
        case 'volume':
          final nextVol = parseDouble(v);
          if (nextVol == null) {
            rejected.add(k);
            break;
          }
          _isMuted = nextVol <= 0;
          if (nextVol > 0) _volumeBeforeMute = nextVol;
          await audio.setMasterVolume(nextVol / 100.0);
          applied[k] = nextVol;
        case 'muted':
          if (v is! bool) {
            rejected.add(k);
            break;
          }
          final nextMuted = v;
          if (nextMuted) {
            final curVol = audio.volume;
            if (curVol > 0) _volumeBeforeMute = curVol;
            _isMuted = true;
            await audio.setMasterVolume(0.0);
          } else {
            final saved = _volumeBeforeMute ?? 0.0;
            final restored = saved > 0 ? saved : 80.0;
            _isMuted = false;
            await audio.setMasterVolume(restored / 100.0);
          }
          applied[k] = nextMuted;
        case 'playbackRate':
          final rate = parseDouble(v);
          if (rate == null || rate <= 0 || rate > 4.0) {
            rejected.add(k);
            break;
          }
          await audio.setPlaybackRate(rate);
          applied[k] = audio.playbackRate;
        case 'loopMode':
          final matched = AudioLoopMode.values.where((m) => m.name == '$v').firstOrNull;
          if (matched == null) {
            rejected.add(k);
          } else {
            audio.setLoopMode(matched);
            applied[k] = matched.name;
          }
        case 'sleepTimerMinutes':
          final mins = parseInt(v);
          if (mins == null || mins < 0) {
            rejected.add(k);
            break;
          }
          timer.startTimer(mins);
          applied[k] = mins;
        case 'stopAfterChapters':
          final chapters = parseInt(v);
          if (chapters == null || chapters < 0) {
            rejected.add(k);
            break;
          }
          timer.setStopAfterChapters(chapters);
          applied[k] = chapters;
        case 'eqPreset':
          final id = '$v'.trim();
          if (id == 'off' || id == 'reset') {
            sfx.resetEq();
            applied[k] = 'off';
          } else if (kMusicEqPresets.any((p) => p.id == id)) {
            sfx.applyPreset(id);
            applied[k] = id;
          } else {
            rejected.add(k);
          }
        case 'pitchRate':
          final rate = parseDouble(v);
          if (rate == null || rate <= 0) {
            rejected.add(k);
            break;
          }
          sfx.setPitchRate(rate);
          applied[k] = rate;
        case 'lyricOffsetDeltaMs':
          final delta = parseInt(v);
          if (delta == null) {
            rejected.add(k);
            break;
          }
          if (delta == 0) {
            audio.resetLyricOffset();
          } else {
            audio.adjustLyricOffset(delta);
          }
          applied[k] = delta;
        default:
          rejected.add(k);
      }
    }

    return (
      ok: applied.isNotEmpty,
      message: applied.isNotEmpty ? 'ok' : '没有可应用的音频配置项',
      applied: applied,
      rejected: rejected,
    );
  }
}
