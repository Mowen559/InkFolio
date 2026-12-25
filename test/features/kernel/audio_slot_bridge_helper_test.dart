import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/player/audio_sound_effect_service.dart';
import 'package:deepcloud_mobile/core/player/sleep_timer_service.dart';
import 'package:deepcloud_mobile/presentation/pages/audio/audio_slot_bridge_helper.dart';

void main() {
  test('PlayerSlotBridge validates new audio commands and config keys', () async {
    final bridge = PlayerSlotBridge.instance;
    bridge.resetForTest();
    final received = <String>[];
    final token = bridge.attachHandler(
      (cmd, payload) async {
        received.add(cmd);
        return true;
      },
      configApplier: (patch) async => (
        ok: true,
        message: 'ok',
        applied: patch,
        rejected: const <String>[],
      ),
    );

    expect((await bridge.dispatchCommand(command: 'next', grantedPermissions: const ['player.control'])).ok, isTrue);
    expect((await bridge.dispatchCommand(command: 'previous', grantedPermissions: const ['player.control'])).ok, isTrue);
    expect((await bridge.dispatchCommand(command: 'seekStep', grantedPermissions: const ['player.control'], payload: {'deltaSeconds': 30})).ok, isTrue);
    expect(received, ['next', 'previous', 'seekStep']);

    final good = await bridge.configure(
      grantedPermissions: const ['player.configure'],
      patch: {
        'loopMode': 'shuffle',
        'sleepTimerMinutes': 30,
        'stopAfterChapters': 2,
        'eqPreset': 'vocal',
        'pitchRate': 1.15,
        'lyricOffsetDeltaMs': 250,
      },
    );
    expect(good.ok, isTrue);
    expect(good.data['rejected'], isEmpty);

    final bad = await bridge.configure(
      grantedPermissions: const ['player.configure'],
      patch: {
        'loopMode': 'bogus',
        'sleepTimerMinutes': 999,
        'stopAfterChapters': 99,
        'pitchRate': 3.5,
        'lyricOffsetDeltaMs': 99999,
      },
    );
    expect(bad.ok, isFalse);
    expect(
      bad.data['rejected'],
      containsAll(['loopMode', 'sleepTimerMinutes', 'stopAfterChapters', 'pitchRate', 'lyricOffsetDeltaMs']),
    );

    bridge.detachHandler(token);
    bridge.resetForTest();
  });

  test('AudioSlotBridgeHelper exposes real capabilities, applies audio config and rejects video keys', () async {
    final audio = AudioService.instance;
    final sfx = AudioSoundEffectService.instance;
    final timer = SleepTimerService.instance;
    sfx.resetForTest();
    timer.startTimer(0);
    timer.setStopAfterChapters(0);

    final helper = AudioSlotBridgeHelper();
    final caps = helper.readCapabilities(audio: audio);
    expect(caps['kind'], 'audio');
    expect(caps['availableLoopModes'], contains('shuffle'));
    expect((caps['availableEqPresets'] as List).isNotEmpty, isTrue);

    final applied = await helper.applyConfig(
      {
        'loopMode': 'singleLoop',
        'sleepTimerMinutes': 15,
        'stopAfterChapters': 1,
        'eqPreset': 'vocal',
        'pitchRate': 1.2,
        'lyricOffsetDeltaMs': 300,
        'volume': 45,
        'muted': true,
        'hwdec': 'no',
      },
      audio: audio,
    );
    expect(applied.ok, isTrue);
    expect(applied.applied.keys, containsAll(['loopMode', 'sleepTimerMinutes', 'stopAfterChapters', 'eqPreset', 'pitchRate', 'lyricOffsetDeltaMs', 'volume', 'muted']));
    expect(applied.rejected, contains('hwdec'));
    expect(audio.loopMode, AudioLoopMode.singleLoop);
    expect(timer.stopAfterChapters, 1);
    expect(sfx.config.activePresetId, 'vocal');
    expect(sfx.config.pitchRate, 1.2);
    expect(audio.lyricOffsetMs, 300);

    final unmute = await helper.applyConfig({'muted': false, 'eqPreset': 'nonexistent', 'lyricOffsetDeltaMs': 0}, audio: audio);
    expect(unmute.applied['muted'], isFalse);
    expect(unmute.rejected, contains('eqPreset'));
    expect(audio.lyricOffsetMs, 0);
    expect(helper.readCapabilities(audio: audio)['volume'], 45.0);

    final resetEq = await helper.applyConfig({'eqPreset': 'off'}, audio: audio);
    expect(resetEq.applied['eqPreset'], 'off');

    timer.startTimer(0);
    timer.setStopAfterChapters(0);
    sfx.resetForTest();
  });
}
