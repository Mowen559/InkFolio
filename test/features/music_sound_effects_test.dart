import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_sound_effect_service.dart';
import 'package:deepcloud_mobile/core/player/models/audio_sound_effect_config.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_sound_effect_sheet.dart';

void main() {
  group('AudioSoundEffectConfig', () {
    test('default config has no active filters', () {
      const cfg = AudioSoundEffectConfig();
      expect(cfg.hasAnyActive, isFalse);
      expect(cfg.buildLibmpvAfFilter(), isEmpty);
    });

    test('builds doublep + lavfi equalizer af chain for lightweight libmpv', () {
      final pop = kMusicEqPresets.firstWhere((e) => e.id == 'pop');
      final cfg = AudioSoundEffectConfig(
        activePresetId: pop.id,
        eqBands: pop.gains,
      );

      final af = cfg.buildLibmpvAfFilter();
      expect(af, startsWith('format=format=doublep,lavfi=['));
      expect(af, endsWith(']'));
      expect(af, contains('equalizer=f=31:t=q:w=1.4:g=-2.0'));
      expect(af, contains('equalizer=f=500:t=q:w=1.4:g=4.0'));
      expect(af, isNot(contains('aecho')));
      expect(af, isNot(contains('extrastereo')));
    });

    test('encodes and decodes config safely while ignoring legacy unsupported fields', () {
      const legacyJson = '{"activePresetId":"rock","eqBands":[20,-20,3,0,0,0,0,0,0,0],"reverbId":"hall","pitchRate":1.25,"pannerEnabled":true,"pannerRadius":12}';

      final decoded = AudioSoundEffectConfig.decode(legacyJson);
      expect(decoded.activePresetId, 'rock');
      expect(decoded.eqBands[0], kMusicEqMaxDb);
      expect(decoded.eqBands[1], kMusicEqMinDb);
      expect(decoded.eqBands[2], 3.0);
      expect(decoded.pitchRate, 1.25);

      final reEncoded = AudioSoundEffectConfig.decode(decoded.encode());
      expect(reEncoded.activePresetId, 'rock');
      expect(reEncoded.pitchRate, 1.25);
    });

    test('guard window ignores non-fatal audio filter renegotiation errors', () {
      final service = AudioSoundEffectService.instance;
      service.setPitchRate(1.24);
      expect(service.isInGuardWindow, isTrue);
      expect(service.shouldIgnorePlaybackError('Could not initialize audio filter lavfi'), isTrue);
      expect(service.shouldIgnorePlaybackError('HTTP 404 Not Found'), isFalse);
      service.resetAll();
    });

    testWidgets('sheet displays 10-band EQ and pitch without unsupported reverb or 3D', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AudioSoundEffectSheet())));
      expect(find.text('均衡器'), findsOneWidget);
      expect(find.textContaining('音调升降'), findsOneWidget);
      expect(find.textContaining('轻量内核下音调通过播放速率联动实现'), findsOneWidget);
      expect(find.text('环境混响音效'), findsNothing);
      expect(find.text('3D 立体环绕（建议耳机）'), findsNothing);
    });
  });

  group('AudioSoundEffectService 音调与倍速统一协调测试', () {
    setUp(() {
      AudioSoundEffectService.instance.resetForTest();
    });

    tearDown(() {
      AudioSoundEffectService.instance.resetForTest();
    });

    test('倍速与音调协同合成速率，重置音调不丢失用户倍速且恢复音高修正', () async {
      final service = AudioSoundEffectService.instance;
      final props = <(String, String)>[];
      final rates = <double>[];
      service.debugSetPropertyOverride = (k, v) async => props.add((k, v));
      service.debugSetRateOverride = (r) async => rates.add(r);

      // 1. 设置 1.5x 倍速、保持默认音调 -> 开启 audio-pitch-correction=yes，速率 1.5
      await service.setBasePlaybackRate(1.5);
      expect(service.basePlaybackRate, 1.5);
      expect(service.effectivePlaybackRate, 1.5);
      expect(props, contains(('audio-pitch-correction', 'yes')));
      expect(rates.last, 1.5);

      // 2. 调音调为 1.2x -> 关闭 audio-pitch-correction，合成速率 1.8，保留 1.5x 倍速记忆
      props.clear();
      rates.clear();
      service.setPitchRate(1.2);
      await service.applyToPlayer(null);
      expect(service.basePlaybackRate, 1.5);
      expect(service.effectivePlaybackRate, 1.8);
      expect(props, contains(('audio-pitch-correction', 'no')));
      expect(rates.last, 1.8);

      // 3. 在非默认音调期间修改倍速为 1.25x -> 复合速率 1.50，不覆写音调 1.2x
      rates.clear();
      await service.setBasePlaybackRate(1.25);
      expect(service.config.pitchRate, 1.2);
      expect(service.effectivePlaybackRate, 1.5);
      expect(rates.last, 1.5);

      // 4. 重置音调 -> 恢复 audio-pitch-correction=yes，同时还原用户倍速 1.25x（而非重置成 1.0）
      props.clear();
      rates.clear();
      service.resetPitch();
      await service.applyToPlayer(null);
      expect(service.config.pitchRate, 1.0);
      expect(service.basePlaybackRate, 1.25);
      expect(props, contains(('audio-pitch-correction', 'yes')));
      expect(rates.last, 1.25);
    });
  });
}
