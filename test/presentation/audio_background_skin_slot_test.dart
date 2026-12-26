import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_background_skin_host.dart';

void main() {
  tearDown(() {
    ContributionRegistry.instance.resetAllForTest();
    PlayerSlotBridge.instance.resetForTest();
  });

  test('SlotAndExtensionRegistry enforces single-select player.background with persistence and disable cleanup', () {
    expect(SlotAndExtensionRegistry.isValidSlotName('player.background'), isTrue);
    final ext = ContributionRegistry.instance.extensions;
    ContributionRegistry.instance.registerBundle(
      const ContributionBundle(
        providerId: 'skin_a',
        slots: [
          ContributedSlotDescriptor(
            id: 'nebula',
            providerId: 'skin_a',
            slot: 'player.background',
            label: '弥散星空',
            carrier: 'webBundle',
            when: "mediaType == 'audio'",
          ),
        ],
      ),
    );
    ContributionRegistry.instance.registerBundle(
      const ContributionBundle(
        providerId: 'skin_b',
        slots: [
          ContributedSlotDescriptor(
            id: 'halo',
            providerId: 'skin_b',
            slot: 'player.background',
            label: '光晕封面',
            carrier: 'webBundle',
            when: "mediaType == 'audio'",
          ),
        ],
      ),
    );

    final list = ext.resolveSlot('player.background', evalContext: const {'mediaType': 'audio'});
    expect(list, hasLength(2));

    ext.setActiveAudioBackground(list.first.uniqueKey);
    expect(ext.resolveActiveAudioBackground()?.id, 'nebula');

    final exported = ext.exportAssembly();
    expect(exported['activeAudioBackground'], list.first.uniqueKey);
    ext.setActiveAudioBackground(null);
    expect(ext.resolveActiveAudioBackground(), isNull);
    ext.importAssembly(exported);
    expect(ext.resolveActiveAudioBackground()?.id, 'nebula');

    ext.setSlotEnabled(list.first.uniqueKey, false);
    expect(ext.resolveActiveAudioBackground(), isNull);
  });

  test('PlayerSlotBridge serializes lyric fields and pushes immediately on lyric line change', () {
    var pushes = 0;
    void listener() => pushes++;
    PlayerSlotBridge.instance.snapshotNotifier.addListener(listener);
    addTearDown(() => PlayerSlotBridge.instance.snapshotNotifier.removeListener(listener));

    PlayerSlotBridge.instance.publishSnapshot(
      const PlayerSlotContextSnapshot(
        mediaType: 'audio',
        title: 'Demo',
        lyricText: '第一句',
        nextLyricText: '第二句',
        lyricIndex: 0,
        dominantColor: '#3366FF',
      ),
    );
    PlayerSlotBridge.instance.publishSnapshot(
      const PlayerSlotContextSnapshot(
        mediaType: 'audio',
        title: 'Demo',
        lyricText: '第二句',
        nextLyricText: '第三句',
        lyricIndex: 1,
        dominantColor: '#3366FF',
      ),
    );

    expect(pushes, 2);
    final json = PlayerSlotBridge.instance.snapshotNotifier.value.toJson();
    expect(json['lyricText'], '第二句');
    expect(json['nextLyricText'], '第三句');
    expect(json['lyricIndex'], 1);
    expect(json['dominantColor'], '#3366FF');
  });

  testWidgets('AudioBackgroundSkinPickerSheet lists mounted skins and toggles active selection', (tester) async {
    ContributionRegistry.instance.registerBundle(
      const ContributionBundle(
        providerId: 'skin_demo',
        slots: [
          ContributedSlotDescriptor(
            id: 'stars',
            providerId: 'skin_demo',
            slot: 'player.background',
            label: '自定义星空',
            carrier: 'webBundle',
            when: "mediaType == 'audio'",
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => AudioBackgroundSkinPickerSheet.show(ctx),
              child: const Text('OPEN_PICKER'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_PICKER'));
    await tester.pumpAndSettle();
    expect(find.text('默认纯净背景'), findsOneWidget);
    expect(find.text('自定义星空'), findsOneWidget);
    expect(find.text('WebBundle 前端包'), findsOneWidget);

    await tester.tap(find.text('自定义星空'));
    await tester.pumpAndSettle();
    expect(ContributionRegistry.instance.extensions.resolveActiveAudioBackground()?.id, 'stars');

    await tester.tap(find.text('OPEN_PICKER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认纯净背景'));
    await tester.pumpAndSettle();
    expect(ContributionRegistry.instance.extensions.resolveActiveAudioBackground(), isNull);
  });
}
