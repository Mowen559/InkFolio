import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/community_plaza_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_checkin_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_profile_entry.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_plaza_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_rule_detail_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_drive_page.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/developer_workbench_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/user_agreement_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';

class _PlazaMockAdapter implements HttpClientAdapter {
  int driveRequests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains('/cloud-shares/me')) {
      driveRequests++;
    }
    return ResponseBody.fromString(
      jsonEncode({
        'code': '200',
        'message': 'success',
        'data': {'records': const [], 'total': 0},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _PlazaMockAdapter adapter;

  setUp(() {
    adapter = _PlazaMockAdapter();
    CloudAuthService.instance.dioForTesting = Dio()..httpClientAdapter = adapter;
  });

  tearDown(() {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );
    CloudAuthService.instance.dioForTesting = Dio();
  });

  testWidgets('离线模式下侧边栏隐藏个人资料、签到条与我的邀请，登录后自动恢复', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    await tester.binding.setSurfaceSize(const Size(390, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikerAccordionSidebar(
            rules: [HikerRule(id: 'r1', title: '测试规则', group: '影视', url: 'hiker://empty')],
            currentRule: null,
            onSelectRule: (_) {},
            onRefreshRules: () {},
            onOpenImport: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HikerSidebarProfileEntry), findsNothing);
    expect(find.byType(HikerSidebarCheckinBar), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_invite')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_apps')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);

    CloudAuthService.instance.setSessionForTesting(
      token: 'tok',
      userId: '1',
      username: 'alice',
      loggedIn: true,
      offlineGuestMode: false,
      sessionHydrated: true,
      notify: true,
    );
    await tester.pumpAndSettle();

    expect(find.byType(HikerSidebarProfileEntry), findsOneWidget);
    expect(find.byType(HikerSidebarCheckinBar), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_invite')), findsNothing);
  });

  testWidgets('离线模式下 SyncPage 保留开发者模式开关但默认不展开 IDE，并保留云端通行证登录通道', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: SyncPage()));
    await tester.pumpAndSettle();

    expect(find.text('云端通行证'), findsOneWidget);
    expect(find.text('离线模式'), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(UserAgreementTile), 250);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings_free_assembly_mode_switch')),
      250,
    );
    expect(find.byType(DeveloperWorkbenchTile), findsOneWidget);
    expect(find.text('开发者模式'), findsOneWidget);
    expect(find.text('代码编译工作台 (IDE)'), findsNothing);
    expect(find.text('开发者'), findsNothing);
  });

  testWidgets('离线模式下规则分享隐藏传口令/我的分享/关注，详情页隐藏点赞关注评论', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    await tester.binding.setSurfaceSize(const Size(430, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: MarketPlazaTabView())));
    await tester.pumpAndSettle();

    expect(find.text('全部公开'), findsOneWidget);
    expect(find.text('别人的分享'), findsOneWidget);
    expect(find.text('我的分享'), findsNothing);
    expect(find.text('传口令 +1墨水'), findsNothing);
    expect(find.text('仅看关注'), findsNothing);
    expect(find.text('登录领墨水'), findsNothing);

    const sample = PlazaRuleCard(
      id: 1,
      ownerUserId: 9,
      ownerUsername: 'author',
      visibility: 'PUBLIC',
      fileType: 'SHORT_TOKEN',
      category: 'tool',
      title: '公开规则',
      summary: '说明',
      activeShareCode: 'PUB001',
      shareUri: 'dccloud://PUB001',
      authorPrice: 0,
      totalInkCost: 1,
      downloadCount: 3,
      likeCount: 2,
      commentCount: 0,
      followerCount: 1,
      likedByMe: false,
      followedByMe: false,
      unlockedByMe: false,
      staleWarning: false,
      staleDays: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlazaRuleDetailSheet(card: sample, onChanged: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('+ 关注作者'), findsNothing);
    expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
    expect(find.text('发送'), findsNothing);
    expect(find.text('登录后可点赞、关注作者与发表评论'), findsNothing);
  });

  testWidgets('离线模式单条分享隐藏云端发布与云空间，未登录进入云空间不请求接口也不报错', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    final rule = HikerRule(id: 'r1', title: '本地影视', url: 'hiker://empty');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => RuleSingleShareSheet.show(
                context: ctx,
                rule: rule,
                onCopyCloudShortCommand: () {},
              ),
              child: const Text('OPEN_SHARE'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_SHARE'));
    await tester.pumpAndSettle();

    expect(find.text('发布到「规则分享」(+1 墨水)'), findsNothing);
    expect(find.text('上传至规则云空间 (dccloud://)'), findsNothing);
    expect(find.text('管理我的规则云空间'), findsNothing);
    expect(find.text('复制离线完整口令'), findsOneWidget);
    expect(find.text('导出 .hkzip 压缩包'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: CloudShareDrivePage()));
    await tester.pumpAndSettle();

    expect(adapter.driveRequests, 0);
    expect(find.text('未登录账号'), findsOneWidget);
    expect(find.text('登录云端通行证后可上传、管理并跨端同步您的个人规则云空间。'), findsOneWidget);
    expect(find.text('前往登录'), findsOneWidget);
  });
}
