import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/custom_slot_models.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_dev_guide.dart';
import 'package:deepcloud_mobile/domain/models/reader_theme.dart';
import 'package:deepcloud_mobile/presentation/kernel/home_slot_hosts.dart';
import 'package:deepcloud_mobile/presentation/kernel/slot_carrier_host.dart';
import 'package:deepcloud_mobile/presentation/kernel/slot_management_domains.dart';
import 'package:deepcloud_mobile/presentation/pages/audio/audio_slot_bridge_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/reader_slot_bridge_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    ContributionRegistry.instance.resetAllForTest();
    UserCustomSlotStore.instance.resetForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  tearDown(() async {
    await UserSlotMountStore.instance.removeByProvider('skin_pkg');
    await UserCustomSlotStore.instance.removeCustomSlot('custom.only_dsl');
    await AppDatabase.instance.clearVar(UserSlotMountStore.storageKey);
    await AppDatabase.instance.clearVar(UserSlotMountStore.assemblyStorageKey);
    await AppDatabase.instance.clearVar(UserCustomSlotStore.storageKey);
    ContributionRegistry.instance.resetAllForTest();
    UserCustomSlotStore.instance.resetForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  test('setSlotOrder preserves other slots and sidebar respects custom order', () {
    final ext = ContributionRegistry.instance.extensions;
    ext.registerBundle(const ContributionBundle(
      providerId: 'p1',
      slots: [
        ContributedSlotDescriptor(id: 'w1', providerId: 'p1', slot: 'home.widgets', label: 'W1', order: 1),
        ContributedSlotDescriptor(id: 'w2', providerId: 'p1', slot: 'home.widgets', label: 'W2', order: 2),
        ContributedSlotDescriptor(id: 's1', providerId: 'p1', slot: 'sidebar.panel', label: 'S1', order: 1),
        ContributedSlotDescriptor(id: 's2', providerId: 'p1', slot: 'sidebar.nav', label: 'S2', order: 2),
      ],
    ));

    ext.setSlotOrder(['p1::w2', 'p1::w1']);
    ext.setSlotOrder(['p1::s2', 'p1::s1']);

    final widgets = ext.resolveSlot('home.widgets');
    expect(widgets.map((e) => e.uniqueKey), ['p1::w2', 'p1::w1']);

    final sidebar = resolveSidebarDynamicSlots();
    expect(sidebar.map((e) => e.uniqueKey), ['p1::s2', 'p1::s1']);
  });

  test('exportAssembly emits explicit nulls so clearing active selections survives import', () {
    final target = SlotAndExtensionRegistry();
    target.setActiveHomeSurface('homeApp::main');
    target.setActiveAudioBackground('skinApp::bg');

    final cleared = SlotAndExtensionRegistry();
    cleared.setActiveHomeSurface(null);
    cleared.setActiveAudioBackground(null);
    final exported = cleared.exportAssembly();

    expect(exported.containsKey('activeHomeSurface'), isTrue);
    expect(exported.containsKey('activeAudioBackground'), isTrue);
    expect(exported['activeHomeSurface'], isNull);
    expect(exported['activeAudioBackground'], isNull);

    target.importAssembly(exported);
    expect(target.activeHomeSurfaceKey, isNull);
    expect(target.activeAudioBackgroundKey, isNull);
  });

  test('media.pipeline.* slots are registered in both allowlist and dev guide', () {
    expect(SlotAndExtensionRegistry.allowedSlots, containsAll([
      'media.pipeline.segment',
      'media.pipeline.manifest',
    ]));
    expect(DeepAppDevGuide.hostMountableSlots, containsAll([
      'media.pipeline.segment',
      'media.pipeline.manifest',
    ]));
    expect(ContributionRegistry.instance.extensions.acceptsSlotName('media.pipeline.segment'), isTrue);
    expect(ContributionRegistry.instance.extensions.acceptsSlotName('media.pipeline.manifest'), isTrue);
  });

  test('filterDomainSlotEntries keeps compound runtime when expressions visible', () {
    final items = [
      const ContributedSlotDescriptor(
        id: 'video_room',
        providerId: 'together',
        slot: 'player.controlBar',
        label: '房间',
        when: "mediaType == 'video' && room.inRoom",
      ),
      const ContributedSlotDescriptor(
        id: 'audio_only',
        providerId: 'together',
        slot: 'player.controlBar',
        label: '音频',
        when: "mediaType == 'audio' && room.inRoom",
      ),
    ];
    final videoMeta = kSlotDomainDefinitions[SlotManageDomain.videoPlayer]!
        .firstWhere((d) => d.id == 'player.controlBar');
    final filtered = filterDomainSlotEntries(items, videoMeta);
    expect(filtered.map((e) => e.id), ['video_room']);
  });

  test('custom slot allowedCarriers, atomic replaceBundleMounts, and active key pruning', () async {
    await UserCustomSlotStore.instance.upsertCustomSlot(const CustomSlotDefinition(
      id: 'custom.only_dsl',
      label: '仅 DSL',
      domain: CustomSlotDomainKey.home,
      allowedCarriers: [SlotCarrier.dsl],
    ));

    await expectLater(
      UserSlotMountStore.instance.upsertMount(const SlotMountDescriptor(
        id: 'bad_carrier',
        providerId: 'web_pkg',
        slot: 'custom.only_dsl',
        carrier: SlotCarrier.webBundle,
        label: '禁止前端包',
      )),
      throwsA(isA<FormatException>()),
    );

    await UserSlotMountStore.instance.replaceBundleMounts(
      providerId: 'skin_pkg',
      nextMounts: const [
        SlotMountDescriptor(
          id: 'bundle_player.background',
          providerId: 'skin_pkg',
          slot: 'player.background',
          carrier: SlotCarrier.webBundle,
          label: '星空背景',
          source: 'bundle',
        ),
        SlotMountDescriptor(
          id: 'bundle_home.widgets',
          providerId: 'skin_pkg',
          slot: 'home.widgets',
          carrier: SlotCarrier.webBundle,
          label: '旧卡片',
          source: 'bundle',
        ),
      ],
    );
    await UserSlotMountStore.instance.setActiveAudioBackground('skin_pkg::bundle_player.background');
    expect(ContributionRegistry.instance.extensions.activeAudioBackgroundKey, 'skin_pkg::bundle_player.background');

    // Invalid batch leaves existing mounts intact
    await expectLater(
      UserSlotMountStore.instance.replaceBundleMounts(
        providerId: 'skin_pkg',
        nextMounts: const [
          SlotMountDescriptor(
            id: 'bundle_home.widgets',
            providerId: 'skin_pkg',
            slot: 'home.widgets',
            carrier: SlotCarrier.webBundle,
            label: '新卡片',
            source: 'bundle',
          ),
          SlotMountDescriptor(
            id: 'bundle_invalid',
            providerId: 'skin_pkg',
            slot: 'nonexistent.slot',
            carrier: SlotCarrier.webBundle,
            label: '非法槽位',
            source: 'bundle',
          ),
        ],
      ),
      throwsA(isA<FormatException>()),
    );
    expect(UserSlotMountStore.instance.mounts, hasLength(2));

    // Upgrading without player.background removes stale mount and prunes active key
    await UserSlotMountStore.instance.replaceBundleMounts(
      providerId: 'skin_pkg',
      nextMounts: const [
        SlotMountDescriptor(
          id: 'bundle_home.widgets',
          providerId: 'skin_pkg',
          slot: 'home.widgets',
          carrier: SlotCarrier.webBundle,
          label: '新卡片',
          source: 'bundle',
        ),
      ],
    );
    expect(UserSlotMountStore.instance.mounts.map((m) => m.slot), ['home.widgets']);
    expect(ContributionRegistry.instance.extensions.activeAudioBackgroundKey, isNull);
  });

  test('bridge applyConfig rejects malformed numeric/bool values without throwing', () async {
    final audioHelper = AudioSlotBridgeHelper();
    final audioRes = await audioHelper.applyConfig(
      {
        'volume': null,
        'playbackRate': 'not_a_number',
        'sleepTimerMinutes': 12.5,
        'stopAfterChapters': 'bad',
        'pitchRate': -1,
        'lyricOffsetDeltaMs': 'oops',
        'muted': 'true',
      },
      audio: AudioService(),
    );
    expect(audioRes.ok, isFalse);
    expect(
      audioRes.rejected,
      containsAll([
        'volume',
        'playbackRate',
        'sleepTimerMinutes',
        'stopAfterChapters',
        'pitchRate',
        'lyricOffsetDeltaMs',
        'muted',
      ]),
    );

    final novelRes = ReaderSlotBridgeHelper.applyNovelConfig(
      {'fontSize': 'bad', 'pageFlipMode': 'yes', 'overlayHidden': 1},
      onFontSize: (_) {},
      onThemeMode: (ReaderThemeMode _) {},
      onPageFlipMode: (_) {},
      onOverlayHidden: (_) {},
    );
    expect(novelRes.ok, isFalse);
    expect(novelRes.rejected, containsAll(['fontSize', 'pageFlipMode', 'overlayHidden']));
  });

  test('matchesWhen supports parentheses, numeric comparisons, negation, quoted ops, and null safety', () {
    final ctx = {
      'mediaType': 'video',
      'room': {'memberCount': 3, 'inRoom': true},
      'title': 'A && B',
      'empty': null,
    };
    expect(
      SlotAndExtensionRegistry.matchesWhen(
        "!(mediaType == 'audio' || room.memberCount <= 1) && title == 'A && B'",
        ctx,
      ),
      isTrue,
    );
    expect(SlotAndExtensionRegistry.matchesWhen('room.memberCount > 3', ctx), isFalse);
    expect(SlotAndExtensionRegistry.matchesWhen('room.memberCount >= 3', ctx), isTrue);
    expect(SlotAndExtensionRegistry.matchesWhen('room.memberCount < 4', ctx), isTrue);
    expect(SlotAndExtensionRegistry.matchesWhen("empty == 'null'", ctx), isFalse);
    expect(SlotAndExtensionRegistry.matchesWhen('empty == null', ctx), isTrue);
    expect(SlotAndExtensionRegistry.matchesWhen('(mediaType == "video"', ctx), isFalse);
    expect(SlotAndExtensionRegistry.matchesWhen(r"${room.memberCount >= 2 && room.inRoom}", ctx), isTrue);
  });

  testWidgets('buildSidebarDynamicSlotHost wires onActionTriggered for action carrier', (tester) async {
    const desc = ContributedSlotDescriptor(
      id: 'act_demo',
      providerId: 'demo',
      slot: 'sidebar.panel',
      label: '快捷操作',
      carrier: 'action',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildSidebarDynamicSlotHost(
            descriptor: desc,
            rules: const [],
            onSelectRule: (_) {},
          ),
        ),
      ),
    );
    final host = tester.widget<SlotCarrierHost>(find.byType(SlotCarrierHost));
    expect(host.onActionTriggered, isNotNull);
    expect(find.text('快捷操作'), findsOneWidget);
  });
}
