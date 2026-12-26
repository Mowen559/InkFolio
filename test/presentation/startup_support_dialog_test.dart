import 'package:deepcloud_mobile/core/auth/cloud_github_oauth_service.dart';
import 'package:deepcloud_mobile/core/config/community_support_links.dart';
import 'package:deepcloud_mobile/core/config/startup_support_prefs.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/startup_support_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final store = <String, String>{};
  var fakeNow = DateTime(2026, 12, 23, 15, 0);

  setUp(() {
    store.clear();
    fakeNow = DateTime(2026, 12, 23, 15, 0);
    StartupSupportPrefs.readerOverride = (k) async => store[k];
    StartupSupportPrefs.writerOverride = (k, v) async => store[k] = v;
    StartupSupportPrefs.nowOverride = () => fakeNow;
    StartupSupportPrefs.instance.resetForTesting();
  });

  tearDown(() {
    StartupSupportPrefs.readerOverride = null;
    StartupSupportPrefs.writerOverride = null;
    StartupSupportPrefs.nowOverride = null;
    StartupSupportPrefs.instance.resetForTesting();
    StartupSupportDialog.resetForTesting();
  });

  testWidgets('StartupSupportDialog renders sponsor, star repos, community banner and handles star click', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final launched = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => StartupSupportDialog.show(
                ctx,
                assetLoaderOverride: (_) async => ByteData(0),
                launcherOverride: (uri) async {
                  launched.add(uri.toString());
                  return true;
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('感谢支持 DeepCloud 开源开发'), findsOneWidget);
    expect(find.text('点亮开源仓库'), findsOneWidget);
    expect(find.text('爱发电赞助码'), findsOneWidget);
    expect(find.text('联系我们 · 官方社区与发版仓库'), findsOneWidget);
    expect(find.text('今日不再提示'), findsOneWidget);

    final sponsorRect = tester.getRect(find.byKey(const ValueKey('startup_support_afdian_slot')));
    final qqRect = tester.getRect(find.byKey(const ValueKey('community_banner_qq_channel')));
    final repo1Rect = tester.getRect(find.byKey(const ValueKey('community_banner_desktop_releases')));
    final repo2Rect = tester.getRect(find.byKey(const ValueKey('community_banner_seacloud_repo')));
    final tgRect = tester.getRect(find.byKey(const ValueKey('community_banner_telegram')));
    expect(qqRect.left, greaterThan(sponsorRect.right));
    expect(repo1Rect.top, greaterThan(qqRect.bottom));
    expect(repo2Rect.top, greaterThan(repo1Rect.bottom));
    expect(tgRect.top, greaterThan(repo2Rect.bottom));
    expect(qqRect.left, closeTo(repo1Rect.left, 0.5));
    expect(qqRect.left, closeTo(repo2Rect.left, 0.5));
    expect(qqRect.left, closeTo(tgRect.left, 0.5));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('startup_star_btn_desktop_releases')));
    await tester.pumpAndSettle();
    expect(launched, [CommunitySupportLinks.desktopReleasesUrl]);
    expect(find.text('已点亮'), findsNothing);
    expect(find.text('去点亮'), findsNWidgets(2));
    expect(StartupSupportPrefs.instance.isRepoStarred('Mowen559/deepcloud-releases'), isFalse);

    // 关闭按钮不写入今日不再提示
    await tester.tap(find.byKey(const ValueKey('startup_support_close_btn')));
    await tester.pumpAndSettle();
    expect(store.containsKey(StartupSupportPrefs.keyDismissedDate), isFalse);
  });

  testWidgets('今日不再提示 suppresses dialog for today and re-enables next day', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => StartupSupportDialog.showIfNeeded(
                ctx,
                enableInTests: true,
                assetLoaderOverride: (_) async => ByteData(0),
              ),
              child: const Text('check'),
            ),
          ),
        ),
      ),
    );

    // 当日第一次弹出
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('startup_support_dialog')), findsOneWidget);

    // 点击「今日不再提示」
    await tester.tap(find.byKey(const ValueKey('startup_support_dismiss_today_btn')));
    await tester.pumpAndSettle();
    expect(store[StartupSupportPrefs.keyDismissedDate], '2026-12-23');
    expect(find.byKey(const ValueKey('startup_support_dialog')), findsNothing);

    // 同日再次检测静默跳过
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('startup_support_dialog')), findsNothing);

    // 次日恢复弹出
    fakeNow = DateTime(2026, 12, 24, 9, 0);
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('startup_support_dialog')), findsOneWidget);
  });

  testWidgets('in-app star succeeds via backend proxy without opening browser', (tester) async {
    final launched = <String>[];
    final starredCalls = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => StartupSupportDialog.show(
                ctx,
                assetLoaderOverride: (_) async => ByteData(0),
                launcherOverride: (uri) async {
                  launched.add(uri.toString());
                  return true;
                },
                starStatusLoaderOverride: (repo) async => GitHubStarStatus(
                  repo: repo,
                  connected: true,
                  canStar: true,
                  starred: false,
                ),
                starActionOverride: (repo) async {
                  starredCalls.add(repo);
                  return GitHubStarStatus(
                    repo: repo,
                    connected: true,
                    canStar: true,
                    starred: true,
                  );
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('一键点亮'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('startup_star_btn_seacloud_repo')));
    await tester.pumpAndSettle();
    expect(starredCalls, ['Mowen559/seacloud']);
    expect(launched, isEmpty);
    expect(find.text('已点亮'), findsOneWidget);
  });

  testWidgets('missing public_repo scope prompts re-auth then stars in-app', (tester) async {
    var authed = false;
    final starredCalls = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => StartupSupportDialog.show(
                ctx,
                assetLoaderOverride: (_) async => ByteData(0),
                starStatusLoaderOverride: (repo) async => GitHubStarStatus(
                  repo: repo,
                  connected: true,
                  canStar: false,
                  starred: false,
                ),
                authorizeStarScopeOverride: () async {
                  authed = true;
                  return true;
                },
                starActionOverride: (repo) async {
                  starredCalls.add(repo);
                  return GitHubStarStatus(
                    repo: repo,
                    connected: true,
                    canStar: true,
                    starred: authed,
                  );
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('授权点亮'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('startup_star_btn_desktop_releases')));
    await tester.pumpAndSettle();
    expect(authed, isTrue);
    expect(starredCalls, ['Mowen559/deepcloud-releases']);
    expect(find.text('已点亮'), findsOneWidget);
  });

  testWidgets('remote starred=false clears stale local starred flag', (tester) async {
    await StartupSupportPrefs.instance.markRepoStarred('Mowen559/deepcloud-releases', starred: true);
    expect(StartupSupportPrefs.instance.isRepoStarred('Mowen559/deepcloud-releases'), isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => StartupSupportDialog.show(
                ctx,
                assetLoaderOverride: (_) async => ByteData(0),
                starStatusLoaderOverride: (repo) async => GitHubStarStatus(
                  repo: repo,
                  connected: true,
                  canStar: true,
                  starred: false,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('已点亮'), findsNothing);
    expect(find.text('一键点亮'), findsNWidgets(2));
    expect(StartupSupportPrefs.instance.isRepoStarred('Mowen559/deepcloud-releases'), isFalse);
  });
}
