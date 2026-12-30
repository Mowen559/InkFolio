import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/presentation/kernel/player_panel_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    UserSlotMountStore.instance.markLoadedForTest();
    ContributionRegistry.instance.extensions.setUserMounts(const []);
    PlayerSlotBridge.instance.recordSeekFrom(null);
  });

  group('Direct-action button plugins & seekBack primitive', () {
    test('publishSnapshot tracks lastSeekFromMs across >3s jumps and resets on media change', () {
      PlayerSlotBridge.instance.publishSnapshot(
        const PlayerSlotContextSnapshot(
          mediaType: 'video',
          title: 'Episode 1',
          positionMs: 12000,
          durationMs: 120000,
        ),
        force: true,
      );
      expect(PlayerSlotBridge.instance.lastSeekFromMs, isNull);

      // Normal 1s playback step should NOT overwrite lastSeekFromMs
      PlayerSlotBridge.instance.publishSnapshot(
        const PlayerSlotContextSnapshot(
          mediaType: 'video',
          title: 'Episode 1',
          positionMs: 13000,
          durationMs: 120000,
        ),
        force: true,
      );
      expect(PlayerSlotBridge.instance.lastSeekFromMs, isNull);

      // Jump > 3s records pre-jump position
      PlayerSlotBridge.instance.publishSnapshot(
        const PlayerSlotContextSnapshot(
          mediaType: 'video',
          title: 'Episode 1',
          positionMs: 65000,
          durationMs: 120000,
        ),
        force: true,
      );
      expect(PlayerSlotBridge.instance.lastSeekFromMs, 13000);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.lastSeekFromMs, 13000);

      // Switching media clears seek history
      PlayerSlotBridge.instance.publishSnapshot(
        const PlayerSlotContextSnapshot(
          mediaType: 'video',
          title: 'Episode 2',
          positionMs: 5000,
          durationMs: 120000,
        ),
        force: true,
      );
      expect(PlayerSlotBridge.instance.lastSeekFromMs, isNull);
    });

    test('seekBack command enforces player.control permission (fail-closed)', () async {
      final calls = <String>[];
      final token = PlayerSlotBridge.instance.attachHandler((cmd, _) async {
        calls.add(cmd);
        return true;
      });
      addTearDown(() => PlayerSlotBridge.instance.detachHandler(token));

      final denied = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'seekBack',
        grantedPermissions: const ['player.read'],
      );
      expect(denied.ok, isFalse);
      expect(calls, isEmpty);

      final allowed = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'seekBack',
        grantedPermissions: const ['player.control'],
      );
      expect(allowed.ok, isTrue);
      expect(calls, ['seekBack']);
    });

    testWidgets('directAction bottom-bar button invokes playerCommand seekBack without opening popup', (tester) async {
      final calls = <String>[];
      final token = PlayerSlotBridge.instance.attachHandler((cmd, _) async {
        calls.add(cmd);
        return true;
      });
      addTearDown(() => PlayerSlotBridge.instance.detachHandler(token));

      await tester.runAsync(() async {
        await UserSlotMountStore.instance.removeBySlot('player.bottomBar.slot3');
        await UserSlotMountStore.instance.upsertMount(
          const SlotMountDescriptor(
            id: 'btn_seek_back',
            providerId: 'demo.seek-back',
            slot: 'player.bottomBar.slot3',
            carrier: SlotCarrier.action,
            label: '回到上次跳转',
            icon: 'history',
            presentation: SlotPresentation.directAction,
            permissions: ['player.control'],
            target: {
              'actions': [
                {
                  'type': 'playerCommand',
                  'command': 'seekBack',
                  'successToast': '已回到上次跳转位置',
                },
              ],
            },
          ),
        );
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: PlayerBottomReservedSlotsBar(mediaType: 'video')),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('bottom_slot_demo.seek-back::btn_seek_back')));
      await tester.pump();

      expect(calls, ['seekBack']);
      expect(find.text('已回到上次跳转位置'), findsOneWidget);
      // No side panel or danmaku bar popup opened
      expect(PlayerSlotPresentationController.instance.hasSidePanel, isFalse);
      expect(PlayerSlotPresentationController.instance.danmakuSlot, isNull);
    });
  });
}
