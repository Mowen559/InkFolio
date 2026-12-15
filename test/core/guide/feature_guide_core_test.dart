import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppSettings.debugVarWriterOverride = null;
    FeatureGuideAnchorRegistry.instance.clearForTest();
  });

  group('AppSettings FeatureGuide state', () {
    test('tracks completion version and resets cleanly', () async {
      final writes = <String, String>{};
      AppSettings.debugVarWriterOverride = (k, v) async => writes[k] = v;

      await AppSettings.instance.setUserAgreementStateForTest(
        featureGuideVersion: '',
        persist: false,
      );
      expect(AppSettings.instance.hasCompletedFeatureGuide, isFalse);

      await AppSettings.instance.markFeatureGuideCompleted();
      expect(AppSettings.instance.hasCompletedFeatureGuide, isTrue);
      expect(
        writes[AppSettings.keyFeatureGuideCompletedVersion],
        AppSettings.currentFeatureGuideVersion,
      );

      await AppSettings.instance.resetFeatureGuide();
      expect(AppSettings.instance.hasCompletedFeatureGuide, isFalse);
      expect(writes[AppSettings.keyFeatureGuideCompletedVersion], '');
    });
  });

  group('FeatureGuideFilter', () {
    const sampleSteps = [
      FeatureGuideStep(
        id: 'sidebar_profile',
        chapter: GuideChapter.sidebarGuide,
        title: '账号头像',
        description: '云端账号入口',
        icon: Icons.person_outline,
        requiresCloudAuth: true,
      ),
      FeatureGuideStep(
        id: 'sidebar_apps',
        chapter: GuideChapter.sidebarGuide,
        title: '小程序',
        description: '本地可用入口',
        icon: Icons.apps_rounded,
      ),
      FeatureGuideStep(
        id: 'usage_home',
        chapter: GuideChapter.usageGuide,
        title: '主页分类浏览',
        description: '浏览当前小程序内容',
        icon: Icons.home_outlined,
        requiresActiveRules: true,
      ),
    ];

    test('filters cloud-only steps in offline mode', () {
      final online = FeatureGuideFilter.filterSteps(sampleSteps, isOfflineOnly: false);
      expect(online.map((s) => s.id), ['sidebar_profile', 'sidebar_apps', 'usage_home']);

      final offline = FeatureGuideFilter.filterSteps(sampleSteps, isOfflineOnly: true);
      expect(offline.map((s) => s.id), ['sidebar_apps', 'usage_home']);
    });

    test('filters active-rule steps when no rules exist', () {
      final noRules = FeatureGuideFilter.filterSteps(
        sampleSteps,
        isOfflineOnly: false,
        hasActiveRules: false,
      );
      expect(noRules.map((s) => s.id), ['sidebar_profile', 'sidebar_apps']);
    });
  });

  group('FeatureGuideAnchorRegistry', () {
    testWidgets('reuses GlobalKey and resolves mounted target rect', (tester) async {
      final registry = FeatureGuideAnchorRegistry.instance;
      final k1 = registry.keyFor('test.box');
      final k2 = registry.keyFor('test.box');
      expect(identical(k1, k2), isTrue);
      expect(registry.resolveTargetRect('test.box'), isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 24, top: 40),
                child: SizedBox(
                  key: k1,
                  width: 120,
                  height: 44,
                ),
              ),
            ),
          ),
        ),
      );

      final rect = registry.resolveTargetRect('test.box');
      expect(rect, isNotNull);
      expect(rect!.left, 24);
      expect(rect.top, 40);
      expect(rect.width, 120);
      expect(rect.height, 44);
    });
  });
}
