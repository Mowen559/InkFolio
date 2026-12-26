import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/presentation/kernel/slot_management_domains.dart';
import 'package:deepcloud_mobile/presentation/kernel/slot_management_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  tearDown(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  test('filterDomainSlotEntries separates video vs audio vs shared slots cleanly', () {
    const slots = [
      ContributedSlotDescriptor(
        id: 'videoOnly',
        providerId: 'p1',
        slot: 'player.controlBar',
        label: '仅视频',
        when: "mediaType == 'video'",
      ),
      ContributedSlotDescriptor(
        id: 'audioOnly',
        providerId: 'p2',
        slot: 'player.overlay',
        label: '仅音频',
        when: "mediaType == 'audio'",
      ),
      ContributedSlotDescriptor(
        id: 'shared',
        providerId: 'p3',
        slot: 'player.overlay',
        label: '音视频通用',
        when: "mediaType == 'video' || mediaType == 'audio'",
      ),
    ];

    final videoOverlayMeta = kSlotDomainDefinitions[SlotManageDomain.videoPlayer]!
        .firstWhere((m) => m.id == 'player.overlay');
    final audioOverlayMeta = kSlotDomainDefinitions[SlotManageDomain.audioPlayer]!
        .firstWhere((m) => m.id == 'player.overlay');
    final videoBarMeta = kSlotDomainDefinitions[SlotManageDomain.videoPlayer]!
        .firstWhere((m) => m.id == 'player.controlBar');

    expect(filterDomainSlotEntries(slots, videoBarMeta).map((e) => e.id).toList(), ['videoOnly']);
    expect(filterDomainSlotEntries(slots, videoOverlayMeta).map((e) => e.id).toList(), ['shared']);
    expect(filterDomainSlotEntries(slots, audioOverlayMeta).map((e) => e.id).toList(), ['audioOnly', 'shared']);

    final sidebarDefs = kSlotDomainDefinitions[SlotManageDomain.sidebar]!;
    expect(sidebarDefs.length, 1);
    expect(sidebarDefs.first.label, '侧边栏扩展');
    const sidebarSlots = [
      ContributedSlotDescriptor(id: 'p1', providerId: 'a', slot: 'sidebar.panel', label: 'P1'),
      ContributedSlotDescriptor(id: 'n1', providerId: 'b', slot: 'sidebar.nav', label: 'N1'),
    ];
    expect(
      filterDomainSlotEntries(sidebarSlots, sidebarDefs.first).map((e) => e.uniqueKey).toList(),
      ['a::p1', 'b::n1'],
    );
  });

  testWidgets('SlotManagementPage displays all 4 domain tabs and toggles author slot state', (tester) async {
    ContributionRegistry.instance.extensions.registerBundle(
      const ContributionBundle(
        providerId: 'demo-app',
        slots: [
          ContributedSlotDescriptor(
            id: 'home_card',
            providerId: 'demo-app',
            slot: 'home.widgets',
            label: '示例主页卡片',
            source: 'author',
          ),
          ContributedSlotDescriptor(
            id: 'video_ov',
            providerId: 'demo-app',
            slot: 'player.overlay',
            label: '视频专属浮层',
            when: "mediaType == 'video'",
            source: 'author',
          ),
          ContributedSlotDescriptor(
            id: 'audio_ov',
            providerId: 'demo-app',
            slot: 'player.overlay',
            label: '音频专属浮层',
            when: "mediaType == 'audio'",
            source: 'author',
          ),
        ],
      ),
    );

    await tester.pumpWidget(const MaterialApp(home: SlotManagementPage()));
    await tester.pumpAndSettle();

    expect(find.text('主页'), findsOneWidget);
    expect(find.text('侧边栏'), findsOneWidget);
    expect(find.text('视频播放器'), findsOneWidget);
    expect(find.text('音频播放器'), findsOneWidget);
    expect(find.text('示例主页卡片'), findsOneWidget);

    // Author slot has switch, no delete icon
    expect(find.byType(Switch), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(ContributionRegistry.instance.extensions.isSlotEnabled('demo-app::home_card'), isFalse);

    // Switch to 视频播放器 tab
    await tester.tap(find.text('视频播放器'));
    await tester.pumpAndSettle();
    expect(find.text('视频专属浮层'), findsOneWidget);
    expect(find.text('音频专属浮层'), findsNothing);

    // Switch to 音频播放器 tab
    await tester.tap(find.text('音频播放器'));
    await tester.pumpAndSettle();
    expect(find.text('音频专属浮层'), findsOneWidget);
    expect(find.text('视频专属浮层'), findsNothing);
  });
}
