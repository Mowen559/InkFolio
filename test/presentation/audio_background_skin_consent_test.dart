import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_permission_store.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_background_skin_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final memDb = <String, String>{};

  setUp(() {
    memDb.clear();
    WebBundlePermissionStore.instance.configureForTest(
      read: (k) async => memDb[k],
      write: (k, v) async => memDb[k] = v,
    );
    UserSlotMountStore.instance.resetForTest();
    ContributionRegistry.instance.resetAllForTest();
  });

  tearDown(() {
    ContributionRegistry.instance.resetAllForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  test('buildAudioSkinForegroundTheme derives dark theme from light base preserving primary hue', () {
    final light = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.light),
    );
    final derived = buildAudioSkinForegroundTheme(light);
    expect(derived.brightness, Brightness.dark);
    expect(derived.scaffoldBackgroundColor, const Color(0xFF060914));

    final dark = ThemeData.dark(useMaterial3: true);
    expect(identical(buildAudioSkinForegroundTheme(dark), dark), isTrue);
  });

  testWidgets('AudioBackgroundSkinBannerLayer allows clicking Allow on pending consent above SafeArea',
      (tester) async {
    bool? decision;
    final banner = ValueNotifier<AudioBackgroundBannerState?>(
      AudioBackgroundBannerState(
        keyId: 'consent_demo',
        isError: false,
        title: '「幻境流光」请求权限',
        body: '• 读写本插件隔离本地存储 (storage.isolated)',
        onDecidePermissions: (allow) => decision = allow,
      ),
    );
    addTearDown(banner.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: Colors.white)),
              AudioBackgroundSkinBannerLayer(bannerListenable: banner),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('audio_bg_consent_banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audio_bg_consent_allow_btn')));
    await tester.pumpAndSettle();

    expect(decision, isTrue);
    expect(banner.value, isNull);
  });

  testWidgets('AudioBackgroundSkinHost reports missing bundle dir via clickable error banner instead of raw exception',
      (tester) async {
    const desc = ContributedSlotDescriptor(
      id: 'missing_bg',
      providerId: 'demo.missing.bg',
      slot: 'player.background',
      label: '已删除皮肤',
      carrier: 'webBundle',
      target: {'bundlePath': r'Z:\definitely_missing_bundle_dir_12345', 'entryHtml': 'index.html'},
      permissions: ['player.read'],
    );
    ContributionRegistry.instance.registerBundle(
      const ContributionBundle(providerId: 'demo.missing.bg', slots: [desc]),
    );
    ContributionRegistry.instance.extensions.setActiveAudioBackground(desc.uniqueKey);

    final banner = ValueNotifier<AudioBackgroundBannerState?>(null);
    bool? visualReady;
    addTearDown(banner.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              AudioBackgroundSkinHost(
                bannerNotifier: banner,
                onVisualReadyChanged: (r) => visualReady = r,
              ),
              AudioBackgroundSkinBannerLayer(bannerListenable: banner),
            ],
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('audio_bg_error_banner')), findsOneWidget);
    expect(find.textContaining('扩展包目录不存在'), findsOneWidget);
    expect(find.textContaining('PathNotFoundException'), findsNothing);
    expect(visualReady, isNot(isTrue));

    await tester.tap(find.byKey(const Key('audio_bg_reset_default_btn')));
    await tester.pumpAndSettle();
    expect(banner.value, isNull);
  });

  testWidgets('promptWebBundleConsentDialog grants sensitive permission explicitly', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await promptWebBundleConsentDialog(
                  ctx,
                  providerId: 'community.aurora.vinyl-mv-stage',
                  title: '幻境流光 · MV 舞台',
                  declaredPermissions: const ['player.read', 'storage.isolated', 'host.toast'],
                );
              },
              child: const Text('PROMPT'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('PROMPT'));
    await tester.pumpAndSettle();
    expect(find.text('扩展权限确认'), findsOneWidget);
    expect(find.textContaining('storage.isolated'), findsOneWidget);

    await tester.tap(find.text('允许并启用'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(
      WebBundlePermissionStore.instance.effectivePermissions(
        'community.aurora.vinyl-mv-stage',
        const ['player.read', 'storage.isolated', 'host.toast'],
      ),
      contains('storage.isolated'),
    );
  });
}
