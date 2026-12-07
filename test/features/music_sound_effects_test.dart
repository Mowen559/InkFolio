import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_sound_effect_service.dart';
import 'package:deepcloud_mobile/core/player/models/audio_sound_effect_config.dart';

void main() {
  group('AudioSoundEffectConfig', () {
    test('default config has no active filters', () {
      const cfg = AudioSoundEffectConfig();
      expect(cfg.hasAnyActive, isFalse);
      expect(cfg.buildLibmpvAfFilter(), isEmpty);
    });

    test('builds equalizer + reverb + extrastereo libmpv af chain', () {
      final pop = kMusicEqPresets.firstWhere((e) => e.id == 'pop');
      final cfg = AudioSoundEffectConfig(
        activePresetId: pop.id,
        eqBands: pop.gains,
        reverbId: 'church',
        pannerEnabled: true,
        pannerRadius: 15,
      );

      final af = cfg.buildLibmpvAfFilter();
      expect(af, contains('equalizer=f=31:t=q:w=1.4:g=-2.0'));
      expect(af, contains('equalizer=f=500:t=q:w=1.4:g=4.0'));
      expect(af, contains('aecho=0.8:0.88:110:0.55'));
      expect(af, contains('extrastereo=m=2.00'));
    });

    test('encodes and decodes config safely with bounds clamping', () {
      const cfg = AudioSoundEffectConfig(
        activePresetId: 'rock',
        eqBands: [20, -20, 3, 0, 0, 0, 0, 0, 0, 0],
        reverbId: 'hall',
        pitchRate: 1.25,
        pannerEnabled: true,
        pannerRadius: 12,
      );

      final decoded = AudioSoundEffectConfig.decode(cfg.encode());
      expect(decoded.activePresetId, 'rock');
      expect(decoded.eqBands[0], kMusicEqMaxDb);
      expect(decoded.eqBands[1], kMusicEqMinDb);
      expect(decoded.eqBands[2], 3.0);
      expect(decoded.reverbId, 'hall');
      expect(decoded.pitchRate, 1.25);
      expect(decoded.pannerEnabled, isTrue);
      expect(decoded.pannerRadius, 12);
    });

    test('guard window ignores non-fatal audio filter renegotiation errors', () {
      final service = AudioSoundEffectService.instance;
      service.setPitchRate(1.24);
      expect(service.isInGuardWindow, isTrue);
      expect(service.shouldIgnorePlaybackError('Could not initialize audio filter lavfi'), isTrue);
      expect(service.shouldIgnorePlaybackError('HTTP 404 Not Found'), isFalse);
      service.resetAll();
    });
  });
}
