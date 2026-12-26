import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/config/community_support_links.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/contact_us_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/contact_us_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/feedback_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/sponsor_author_page.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/sponsor_author_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 1x1 透明合法 PNG 字节，用于测试自定义加载分支
final Uint8List _kValid1x1Png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  String? clipboardText;

  setUpAll(() async {
    await AppDatabase.instance.database;
    await AppSettings.instance.init();
  });

  setUp(() {
    clipboardText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        clipboardText = args?['text']?.toString();
      }
      return null;
    });
  });

  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('ContactUsTile 点击弹出极简图标联系方式弹窗（QQ、仓库1、仓库2、TG）且不展示长链接', (tester) async {
    final launchedUris = <String>[];
    var shouldSucceed = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ContactUsTile(
              isDark: false,
              launcherOverride: (uri) async {
                launchedUris.add(uri.toString());
                return shouldSucceed;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('联系我们'), findsOneWidget);
    expect(find.text('QQ · 仓库1 · 仓库2 · TG'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sync_contact_us_tile')));
    await tester.pumpAndSettle();

    expect(find.byType(ContactUsDialog), findsOneWidget);
    expect(find.text('QQ'), findsOneWidget);
    expect(find.text('仓库1'), findsOneWidget);
    expect(find.text('仓库2'), findsOneWidget);
    expect(find.text('TG'), findsOneWidget);
    // 严格不展示长串网址
    expect(find.textContaining('https://'), findsNothing);
    expect(find.textContaining('Mowen559/'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('contact_link_qq_channel')));
    await tester.tap(find.byKey(const ValueKey('contact_link_desktop_releases')));
    await tester.tap(find.byKey(const ValueKey('contact_link_seacloud_repo')));
    await tester.tap(find.byKey(const ValueKey('contact_link_telegram')));
    await tester.pumpAndSettle();

    expect(launchedUris, [
      CommunitySupportLinks.qqChannelUrl,
      CommunitySupportLinks.desktopReleasesUrl,
      CommunitySupportLinks.seacloudRepoUrl,
      CommunitySupportLinks.telegramUrl,
    ]);
    expect(clipboardText, isNull);

    // 模拟外部拉起失败 -> 自动复制目标链接
    shouldSucceed = false;
    await tester.tap(find.byKey(const ValueKey('contact_link_telegram')));
    await tester.pumpAndSettle();
    expect(clipboardText, CommunitySupportLinks.telegramUrl);
    expect(find.textContaining('已复制链接'), findsOneWidget);

    // 长按复制仓库2链接
    clipboardText = null;
    await tester.longPress(find.byKey(const ValueKey('contact_link_seacloud_repo')));
    await tester.pumpAndSettle();
    expect(clipboardText, CommunitySupportLinks.seacloudRepoUrl);
  });

  testWidgets('SyncPage 关于与支持展示联系我们与赞赏作者，点击进入爱发电赞助页面', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: SyncPage()));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byType(SponsorAuthorTile), 250);
    await tester.pumpAndSettle();

    expect(find.byType(ContactUsTile), findsOneWidget);
    expect(find.byType(SponsorAuthorTile), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sync_sponsor_author_tile')));
    await tester.pumpAndSettle();

    expect(find.byType(SponsorAuthorPage), findsOneWidget);
    expect(find.text('爱发电赞助码'), findsOneWidget);
    expect(find.text('支付宝付款码'), findsNothing);
    expect(find.text('微信付款码'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SponsorAuthorPage 资源缺失时安全展示占位提示及三渠道快捷跳转（窄屏与宽屏无溢出）', (tester) async {
    final launchedUris = <String>[];

    for (final size in const [Size(375, 812), Size(1200, 800)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: SponsorAuthorPage(
            assetLoaderOverride: (_) async => null,
            launcherOverride: (uri) async {
              launchedUris.add(uri.toString());
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sponsor_afdian_slot')), findsOneWidget);
      expect(find.text('爱发电赞助码'), findsOneWidget);
      expect(find.text('预留收款码位置'), findsOneWidget);
      expect(find.text(CommunitySupportLinks.afdianQrAssetPath), findsOneWidget);
      expect(find.byKey(const ValueKey('community_banner_qq_channel')), findsOneWidget);
      expect(find.byKey(const ValueKey('community_banner_desktop_releases')), findsOneWidget);
      expect(find.byKey(const ValueKey('community_banner_seacloud_repo')), findsOneWidget);
      expect(find.byKey(const ValueKey('community_banner_telegram')), findsOneWidget);
      expect(find.text('仓库1'), findsOneWidget);
      expect(find.text('仓库2'), findsOneWidget);
      expect(find.text('TG'), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.byKey(const ValueKey('community_banner_desktop_releases')));
    await tester.tap(find.byKey(const ValueKey('community_banner_seacloud_repo')));
    await tester.tap(find.byKey(const ValueKey('community_banner_telegram')));
    await tester.pumpAndSettle();
    expect(launchedUris, [
      CommunitySupportLinks.desktopReleasesUrl,
      CommunitySupportLinks.seacloudRepoUrl,
      CommunitySupportLinks.telegramUrl,
    ]);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('SponsorAuthorPage 默认从真实资源包加载爱发电赞助码并支持点击放大预览', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: SponsorAuthorPage()));
    await tester.pumpAndSettle();

    expect(find.text('预留收款码位置'), findsNothing);
    expect(find.text('扫码支持莫问创作 deepcloud 墨海云笈（点击放大）'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sponsor_afdian_slot')));
    await tester.pumpAndSettle();
    expect(find.text('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SponsorAuthorPage 注入自定义字节时正常渲染图片并支持点击放大', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: SponsorAuthorPage(
          assetLoaderOverride: (_) async => ByteData.view(_kValid1x1Png.buffer),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sponsor_afdian_slot')));
    await tester.pumpAndSettle();
    expect(find.text('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FeedbackDialog 不再重复渲染联系我们外部社区卡片', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FeedbackDialog(embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('联系方式 (选填)'), findsOneWidget);
    expect(find.text('联系我们 · 官方社区与发版仓库'), findsNothing);
    expect(find.byKey(const ValueKey('community_banner_qq_channel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HikerAccordionSidebar 离线与在线均显示赞赏作者并在第二栏内嵌展示爱发电赞助码（极窄 330px 无溢出）', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 330,
            height: 760,
            child: HikerAccordionSidebar(
              rules: [
                HikerRule(id: 'r1', title: '测试规则', group: '影视', url: 'hiker://empty'),
              ],
              currentRule: null,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
              onOpenSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final sponsorNav = find.byKey(const ValueKey('sidebar_nav_sponsor'));
    expect(sponsorNav, findsOneWidget);
    expect(find.text('赞赏作者'), findsOneWidget);

    await tester.tap(sponsorNav);
    await tester.pumpAndSettle();

    expect(find.byType(SponsorAuthorPage), findsOneWidget);
    expect(find.text('爱发电赞助码'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
