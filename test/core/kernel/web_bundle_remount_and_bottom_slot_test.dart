import 'dart:io';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_mount_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_bottom_controls_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    UserSlotMountStore.instance.markLoadedForTest();
    ContributionRegistry.instance.extensions.setUserMounts(const []);
  });

  group('WebBundle free mounting & bottom slot parity', () {
    test('relocateOrCopySlotMount moves WebBundle to player.bottomBar.slot1 without deleting bundleDir', () async {
      final tmp = await Directory.systemTemp.createTemp('mohai_relocate_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      await File('${tmp.path}${Platform.pathSeparator}index.html').writeAsString('<h1>demo</h1>');

      final initial = SlotMountDescriptor(
        id: 'bundle_player.subtitleOverlay',
        providerId: 'demo.bilingual-subtitle',
        slot: 'player.subtitleOverlay',
        carrier: SlotCarrier.webBundle,
        label: '双语字幕演示插件',
        source: 'bundle',
        permissions: const ['subtitle.transform'],
        target: {'bundlePath': tmp.path, 'entryHtml': 'index.html'},
      );
      await UserSlotMountStore.instance.upsertMount(initial);

      final installed = await listAvailableWebBundles();
      expect(installed.any((b) => b.providerId == 'demo.bilingual-subtitle'), isTrue);

      await relocateOrCopySlotMount(
        existing: initial,
        targetSlot: 'player.bottomBar.slot1',
        presentation: SlotPresentation.danmakuBar,
        whenExpr: "mediaType == 'video'",
        label: '双语字幕',
        moveInsteadOfCopy: true,
      );

      final mounts = UserSlotMountStore.instance.mounts
          .where((m) => m.providerId == 'demo.bilingual-subtitle')
          .toList();
      expect(mounts.length, 1);
      expect(mounts.first.slot, 'player.bottomBar.slot1');
      expect(mounts.first.presentation, SlotPresentation.danmakuBar);
      expect(mounts.first.permissions, ['subtitle.transform']);
      expect(mounts.first.target['bundlePath'], tmp.path);
      expect(await tmp.exists(), isTrue);
      expect(await File('${tmp.path}${Platform.pathSeparator}index.html').exists(), isTrue);
    });

    test('relocateOrCopySlotMount copy mode keeps original mount and adds bottom slot mount', () async {
      const initial = SlotMountDescriptor(
        id: 'bundle_player.subtitleOverlay',
        providerId: 'demo.copy-sub',
        slot: 'player.subtitleOverlay',
        carrier: SlotCarrier.webBundle,
        label: '双语字幕',
        source: 'bundle',
        permissions: ['subtitle.transform'],
        target: {'bundlePath': '/tmp/nonexistent_copy_demo', 'entryHtml': 'index.html'},
      );
      await UserSlotMountStore.instance.upsertMount(initial);

      await relocateOrCopySlotMount(
        existing: initial,
        targetSlot: 'player.bottomBar.slot2',
        presentation: SlotPresentation.modal,
        whenExpr: null,
        label: '字幕开关',
        moveInsteadOfCopy: false,
      );

      final slots = UserSlotMountStore.instance.mounts
          .where((m) => m.providerId == 'demo.copy-sub')
          .map((m) => m.slot)
          .toSet();
      expect(slots, containsAll(['player.subtitleOverlay', 'player.bottomBar.slot2']));
    });

    testWidgets('PlayerBottomControlsLayout renders bottom reserved slot in centered mode', (tester) async {
      await tester.runAsync(() async {
        await UserSlotMountStore.instance.removeBySlot('player.bottomBar.slot1');
        await UserSlotMountStore.instance.upsertMount(
          const SlotMountDescriptor(
            id: 'pin_bottom_sub',
            providerId: 'demo.bilingual-subtitle',
            slot: 'player.bottomBar.slot1',
            carrier: SlotCarrier.webBundle,
            label: '双语字幕',
            icon: 'subtitles',
            presentation: SlotPresentation.danmakuBar,
            target: {'bundlePath': '/tmp/demo', 'entryHtml': 'index.html'},
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 960,
              child: PlayerBottomControlsLayout.buildAdaptiveRow(
                centered: true,
                primaryControls: const Text('PLAY'),
                secondaryActions: const Text('EP'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('bottom_slot_demo.bilingual-subtitle::pin_bottom_sub')), findsOneWidget);
    });
  });
}
