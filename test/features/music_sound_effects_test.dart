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

    testWidgets('sheet displays 10-band EQ and pitch with tempo compensation hint without unsupported reverb or 3D', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AudioSoundEffectSheet())));
      expect(find.text('均衡器'), findsOneWidget);
      expect(find.textContaining('音调升降'), findsOneWidget);
      expect(find.textContaining('变调时自动补偿音速'), findsOneWidget);
      expect(find.text('环境混响音效'), findsNothing);
      expect(find.text('3D 立体环绕（建议耳机）'), findsNothing);
    });
  });

  group('AudioSoundEffectService 变调音速补偿与倍速协同测试', () {
    setUp(() {
      AudioSoundEffectService.instance.resetForTest();
    });

    tearDown(() {
      AudioSoundEffectService.instance.resetForTest();
    });

    test('变调时前置 scaletempo 补偿音速使实际播放节奏保持用户倍速，重置恢复正常', () async {
      final service = AudioSoundEffectService.instance;
      final props = <(String, String)>[];
      final rates = <double>[];
      service.debugSetPropertyOverride = (k, v) async => props.add((k, v));
      service.debugSetRateOverride = (r) async => rates.add(r);

      // 1. 设置 1.5x 倍速、保持默认音调 -> 开启 audio-pitch-correction=yes，无 scaletempo，速率 1.5
      await service.setBasePlaybackRate(1.5);
      expect(service.basePlaybackRate, 1.5);
      expect(service.effectivePlaybackRate, 1.5);
      expect(service.tempoCompensateScale, 1.0);
      expect(props, contains(('af', '')));
      expect(props, contains(('audio-pitch-correction', 'yes')));
      expect(rates.last, 1.5);

      // 2. 调音调为 1.2x -> 关闭 audio-pitch-correction，mpv 速率设为 1.2，af 自动附加 scaletempo 1.5/1.2=1.250 补偿回 1.5x 音速
      props.clear();
      rates.clear();
      service.setPitchRate(1.2);
      await service.applyToPlayer(null);
      expect(service.basePlaybackRate, 1.5);
      expect(service.effectivePlaybackRate, 1.5);
      expect(service.tempoCompensateScale, 1.25);
      expect(props, contains(('af', 'scaletempo=scale=1.250:speed=none')));
      expect(props, contains(('audio-pitch-correction', 'no')));
      expect(rates.last, 1.2);

      // 3. 在非默认音调 1.2x 期间切回 1.0x 正常倍速，且叠开流行 EQ -> scaletempo 0.833 与 doublep equalizer 共存
      props.clear();
      rates.clear();
      service.applyPreset('pop');
      await service.setBasePlaybackRate(1.0);
      expect(service.config.pitchRate, 1.2);
      expect(service.tempoCompensateScale, 0.833);
      expect(
        props.any((p) =>
            p.$1 == 'af' &&
            p.$2.startsWith('scaletempo=scale=0.833:speed=none,format=format=doublep,lavfi=[')),
        isTrue,
      );
      expect(rates, isEmpty);

      // 4. 重置音调 -> 撤销 scaletempo（仅留 EQ），恢复 audio-pitch-correction=yes 与用户倍速 1.0x
      props.clear();
      rates.clear();
      service.resetPitch();
      await service.applyToPlayer(null);
      expect(service.config.pitchRate, 1.0);
      expect(service.basePlaybackRate, 1.0);
      expect(service.tempoCompensateScale, 1.0);
      expect(props, contains(('audio-pitch-correction', 'yes')));
      expect(props.any((p) => p.$1 == 'af' && p.$2.startsWith('format=format=doublep,lavfi=[')), isTrue);
      expect(rates.last, 1.0);
    });
  });
}
