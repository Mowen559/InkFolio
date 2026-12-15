import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_scripts.dart';
import 'package:deepcloud_mobile/presentation/components/guide/feature_guide_hub_dialog.dart';
import 'package:deepcloud_mobile/presentation/components/guide/feature_spotlight_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FeatureSpotlightOverlay.dismiss();
    FeatureGuideAnchorRegistry.instance.clearForTest();
  });

  group('FeatureGuideScripts', () {
    test('covers import, usage, and all sidebar sections with offline & empty-rule filtering', () {
      final onlineSidebar = FeatureGuideScripts.stepsForChapter(
        GuideChapter.sidebarGuide,
        isOfflineOnly: false,
      );
      expect(onlineSidebar.any((s) => s.id == 'sidebar_profile'), isTrue);
      expect(onlineSidebar.any((s) => s.id == 'sidebar_checkin'), isTrue);
      expect(onlineSidebar.any((s) => s.id == 'sidebar_nav_invite'), isTrue);
      expect(onlineSidebar.any((s) => s.id == 'sidebar_apps_list'), isTrue);
      expect(onlineSidebar.any((s) => s.id == 'sidebar_nav_settings'), isTrue);

      final offlineSidebar = FeatureGuideScripts.stepsForChapter(
        GuideChapter.sidebarGuide,
        isOfflineOnly: true,
      );
      expect(offlineSidebar.any((s) => s.requiresCloudAuth), isFalse);
      expect(offlineSidebar.any((s) => s.id == 'sidebar_nav_apps'), isTrue);

      final emptyUsage = FeatureGuideScripts.stepsForChapter(
        GuideChapter.usageGuide,
        isOfflineOnly: false,
        hasActiveRules: false,
      );
      expect(emptyUsage.map((s) => s.id), ['usage_empty_market', 'usage_empty_import']);

      final activeUsage = FeatureGuideScripts.stepsForChapter(
        GuideChapter.usageGuide,
        isOfflineOnly: false,
        hasActiveRules: true,
      );
      expect(activeUsage.any((s) => s.id == 'usage_menu_switch'), isTrue);
      expect(activeUsage.any((s) => s.id == 'usage_first_item'), isTrue);

      final fullWithRules = FeatureGuideScripts.fullTourSteps(
        isOfflineOnly: false,
        hasActiveRules: true,
      );
      expect(fullWithRules.first.chapter, GuideChapter.usageGuide);
      expect(fullWithRules.first.id, 'usage_menu_switch');

      final fullNoRules = FeatureGuideScripts.fullTourSteps(
        isOfflineOnly: false,
        hasActiveRules: false,
      );
      expect(fullNoRules.first.chapter, GuideChapter.importGuide);
      expect(fullNoRules.first.id, 'import_empty_repo');
    });
  });

  group('FeatureSpotlightOverlay & FeatureGuideHubDialog', () {
    testWidgets('allows tapping inside hole to trigger real button and auto-advance while blocking outside taps', (tester) async {
      int holeBtnTaps = 0;
      int outsideBtnTaps = 0;

      const steps = [
        FeatureGuideStep(
          id: 'tap_hole_step',
          chapter: GuideChapter.usageGuide,
          title: '点击高亮按钮',
          description: '可直接点击孔内按钮',
          icon: Icons.touch_app_outlined,
          anchorId: 'test.hole_btn',
          advanceOnTargetTap: true,
        ),
        FeatureGuideStep(
          id: 'after_tap_step',
          chapter: GuideChapter.usageGuide,
          title: '联动下一步',
          description: '已自动推进',
          icon: Icons.check_circle_outline,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FeatureGuideAnchor(
                    anchorId: 'test.hole_btn',
                    child: ElevatedButton(
                      onPressed: () => holeBtnTaps++,
                      child: const Text('TargetBtn'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => outsideBtnTaps++,
                    child: const Text('OutsideBtn'),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () {
                      FeatureSpotlightOverlay.show(ctx, steps: steps);
                    },
                    child: const Text('Start'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('点击高亮按钮'), findsOneWidget);

      // Tapping outside button is blocked by 4-quadrant scrim
      await tester.tap(find.text('OutsideBtn'), warnIfMissed: false);
      await tester.pump();
      expect(outsideBtnTaps, 0);

      // Tapping highlighted button passes through to real button AND advances step
      await tester.tap(find.text('TargetBtn'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(holeBtnTaps, 1);
      expect(find.text('联动下一步'), findsOneWidget);
    });

    testWidgets('bringToFront preserves step index above newly pushed dialog', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  FeatureSpotlightOverlay.show(
                    ctx,
                    steps: const [
                      FeatureGuideStep(
                        id: 's1',
                        chapter: GuideChapter.importGuide,
                        title: '第一步',
                        description: '第一步说明',
                        icon: Icons.looks_one_outlined,
                      ),
                      FeatureGuideStep(
                        id: 's2',
                        chapter: GuideChapter.importGuide,
                        title: '弹窗置顶第二步',
                        description: '弹窗上方高亮',
                        icon: Icons.looks_two_outlined,
                      ),
                    ],
                    onPrepareStep: (step) async {
                      if (step.id == 's2') {
                        showDialog<void>(
                          context: ctx,
                          builder: (_) => const AlertDialog(title: Text('DemoDialog')),
                        );
                        await Future<void>.delayed(const Duration(milliseconds: 50));
                        FeatureSpotlightOverlay.bringToFront();
                      }
                    },
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('第一步'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('guide_next_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();

      expect(find.text('DemoDialog'), findsOneWidget);
      expect(find.text('弹窗置顶第二步'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
    });

    testWidgets('closes safely on Escape key and supports Hub chapter selection', (tester) async {
      bool skipped = false;
      GuideChapter? pickedChapter;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Column(
                children: [
                  ElevatedButton(
                    onPressed: () {
                      FeatureSpotlightOverlay.show(
                        ctx,
                        steps: const [
                          FeatureGuideStep(
                            id: 'esc_1',
                            chapter: GuideChapter.usageGuide,
                            title: 'ESC 测试',
                            description: '测试返回关闭',
                            icon: Icons.info_outline,
                          ),
                        ],
                        onSkipped: () => skipped = true,
                      );
                    },
                    child: const Text('Overlay'),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      FeatureGuideHubDialog.show(
                        ctx,
                        hasActiveRules: false,
                        onStartFullTour: () {},
                        onStartChapter: (c) => pickedChapter = c,
                      );
                    },
                    child: const Text('Hub'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Overlay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('ESC 测试'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(skipped, isTrue);
      expect(FeatureSpotlightOverlay.isShowing, isFalse);

      await tester.tap(find.text('Hub'));
      await tester.pumpAndSettle();
      expect(find.text('墨海云笈 · 新手功能引导'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('guide_hub_chapter_sidebarGuide')));
      await tester.pumpAndSettle();
      expect(pickedChapter, GuideChapter.sidebarGuide);
    });

    testWidgets('keeps controls inside viewport without overflow on tiny 320x568 phone screen', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const steps = [
        FeatureGuideStep(
          id: 'small_mid',
          chapter: GuideChapter.importGuide,
          title: '小屏中间控件适配测试标题非常长也能换行展示',
          description: '这是一段在 320x568 超小手机屏上测试居中偏下目标位置的详细说明文案，确保底部操作按钮不会被屏幕边缘裁切。',
          icon: Icons.phone_android_outlined,
          anchorId: 'test.small_mid_btn',
          tips: ['第一条说明在窄屏也能自动换行', '第二条说明确保按钮固定可见'],
          actionLabel: '立即试一试该功能',
          quickAction: GuideQuickAction.openMarket,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Stack(
                children: [
                  Positioned(
                    left: 20,
                    top: 250,
                    child: FeatureGuideAnchor(
                      anchorId: 'test.small_mid_btn',
                      child: ElevatedButton(onPressed: () {}, child: const Text('MidBtn')),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    top: 10,
                    child: ElevatedButton(
                      onPressed: () => FeatureSpotlightOverlay.show(ctx, steps: steps),
                      child: const Text('OpenSmall'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenSmall'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final nextRect = tester.getRect(find.byKey(const ValueKey('guide_next_btn')));
      final skipRect = tester.getRect(find.byKey(const ValueKey('guide_skip_btn')));
      expect(nextRect.bottom <= 568, isTrue);
      expect(nextRect.top >= 0, isTrue);
      expect(nextRect.right <= 320, isTrue);
      expect(skipRect.left >= 0, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
