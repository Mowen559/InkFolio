import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/presentation/components/browser/quark_browser_bars.dart';
import 'package:deepcloud_mobile/presentation/components/browser/quark_browser_models.dart';
import 'package:deepcloud_mobile/presentation/kernel/player_slot_hosts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    PlayerOverlayAdapterRegistry.instance.clearForTest();
  });

  tearDown(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    PlayerOverlayAdapterRegistry.instance.clearForTest();
  });

  group('PlayerOverlaySlotHost', () {
    testWidgets('mounts zero overlay widgets when together-room is not installed', (tester) async {
      PlayerOverlayAdapterRegistry.instance.register(
        'together.partyOverlay',
        (_, {required overDarkVideo, required showTopStatusPill, required controlsVisible, required evalContext}) =>
            const Text('PartyOverlayActive'),
        fallbackWhenProviderId: 'together-room',
        legacyActive: (_) => true,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerOverlaySlotHost(mediaType: 'video'),
          ),
        ),
      );
      expect(find.text('PartyOverlayActive'), findsNothing);
    });

    testWidgets('mounts adapter when explicit player.overlay slot matches mediaType', (tester) async {
      PlayerOverlayAdapterRegistry.instance.register(
        'together.partyOverlay',
        (_, {required overDarkVideo, required showTopStatusPill, required controlsVisible, required evalContext}) =>
            Text('Overlay:${evalContext['mediaType']}'),
        fallbackWhenProviderId: 'together-room',
      );
      ContributionRegistry.instance.extensions.registerBundle(
        const ContributionBundle(
          providerId: 'together-room',
          slots: [
            ContributedSlotDescriptor(
              id: 'together_player_overlay',
              providerId: 'together-room',
              slot: 'player.overlay',
              carrier: 'action',
              when: "mediaType == 'video' || mediaType == 'audio'",
              component: {'type': 'builtinOverlay', 'id': 'together.partyOverlay'},
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerOverlaySlotHost(mediaType: 'audio'),
          ),
        ),
      );
      expect(find.text('Overlay:audio'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerOverlaySlotHost(mediaType: 'image'),
          ),
        ),
      );
      expect(find.text('Overlay:image'), findsNothing);
    });

    testWidgets('falls back cleanly for legacy together-room without player.overlay and unmounts when removed',
        (tester) async {
      PlayerOverlayAdapterRegistry.instance.register(
        'together.partyOverlay',
        (_, {required overDarkVideo, required showTopStatusPill, required controlsVisible, required evalContext}) =>
            const Text('LegacyOverlay'),
        fallbackWhenProviderId: 'together-room',
        legacyActive: (_) => true,
      );
      ContributionRegistry.instance.extensions.registerBundle(
        const ContributionBundle(
          providerId: 'together-room',
          slots: [
            ContributedSlotDescriptor(
              id: 'together_sidebar',
              providerId: 'together-room',
              slot: 'sidebar.panel',
              label: '一起听·看',
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerOverlaySlotHost(mediaType: 'video'),
          ),
        ),
      );
      expect(find.text('LegacyOverlay'), findsOneWidget);

      ContributionRegistry.instance.extensions.unregisterByProvider('together-room');
      ContributionRegistry.instance.notifyContributionChanged();
      await tester.pump();
      expect(find.text('LegacyOverlay'), findsNothing);
    });
  });

  group('PlayerSidePanelToggleButton & PlayerSidePanelSheet', () {
    testWidgets('hides toggle button when player.sidePanel is empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerSidePanelToggleButton(evalContext: {'mediaType': 'video'}),
          ),
        ),
      );
      expect(find.byIcon(Icons.view_sidebar_outlined), findsNothing);
    });

    testWidgets('shows toggle button and reflows video stage beside docked panel with slot switcher', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(PlayerSlotPresentationController.instance.clearAll);

      ContributionRegistry.instance.extensions.setUserMounts([
        const ContributedSlotDescriptor(
          id: 'p1',
          providerId: 'ext-one',
          slot: 'player.sidePanel',
          label: '房间面板',
          carrier: 'action',
          order: 10,
        ),
        const ContributedSlotDescriptor(
          id: 'p2',
          providerId: 'ext-two',
          slot: 'player.sidePanel',
          label: '笔记工具',
          carrier: 'action',
          order: 20,
        ),
      ]);

      double? observedStageWidth;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSplitStageHost(
              stageBuilder: (w, h) {
                observedStageWidth = w;
                return const Center(
                  child: PlayerSidePanelToggleButton(evalContext: {'mediaType': 'video'}),
                );
              },
            ),
          ),
        ),
      );
      expect(observedStageWidth, 1280);

      final btn = find.byIcon(Icons.view_sidebar_outlined);
      expect(btn, findsOneWidget);

      await tester.tap(btn);
      await tester.pumpAndSettle();

      // Video stage genuinely shrinks to make room for 390px docked side panel (zero occlusion!)
      expect(observedStageWidth, 1280 - PlayerSlotPresentationController.sidePanelWidth);
      expect(find.byType(ChoiceChip), findsNWidgets(2));
      expect(find.text('房间面板'), findsWidgets);
      expect(find.text('笔记工具'), findsOneWidget);

      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pumpAndSettle();
      expect(find.text('笔记工具'), findsNWidgets(2));

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(observedStageWidth, 1280);
    });

    testWidgets('supports 4 reserved bottom slots and danmakuBar + modal presentations', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(PlayerSlotPresentationController.instance.clearAll);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSplitStageHost(
              stageBuilder: (_, __) => const Center(child: PlayerBottomReservedSlotsBar(mediaType: 'video')),
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.forum_outlined), findsNothing);

      ContributionRegistry.instance.extensions.setUserMounts([
        const ContributedSlotDescriptor(
          id: 'dm_slot',
          providerId: 'ext-dm',
          slot: 'player.bottomBar.slot1',
          label: '影评弹幕条',
          icon: 'chat',
          carrier: 'action',
          presentation: 'danmakuBar',
        ),
        const ContributedSlotDescriptor(
          id: 'md_slot',
          providerId: 'ext-md',
          slot: 'player.bottomBar.slot4',
          label: '影评弹窗',
          icon: 'description',
          carrier: 'action',
          presentation: 'modal',
        ),
      ]);
      ContributionRegistry.instance.notifyContributionChanged();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('bottom_slot_player.bottomBar.slot1')));
      await tester.pumpAndSettle();
      expect(find.text('影评弹幕条'), findsNWidgets(2));
      expect(PlayerSlotPresentationController.instance.danmakuSlot?.id, 'dm_slot');

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(PlayerSlotPresentationController.instance.danmakuSlot, isNull);

      await tester.tap(find.byKey(const ValueKey('bottom_slot_player.bottomBar.slot4')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('QuarkBrowserDesktopBar renders cleanly with zero overflow inside 390px side panel', (tester) async {
      final ctrl = TextEditingController();
      final focus = FocusNode();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                child: QuarkBrowserDesktopBar(
                  tab: QuarkTabEntry(id: 't1', title: '起始页', url: 'about:blank'),
                  addressController: ctrl,
                  addressFocus: focus,
                  showStart: true,
                  isBookmarked: false,
                  tabCount: 1,
                  onBack: () {},
                  onForward: () {},
                  onReload: () {},
                  onHome: () {},
                  onSubmit: (_) {},
                  onToggleBookmark: () {},
                  onOpenTabSwitcher: () {},
                  onMenuAction: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
