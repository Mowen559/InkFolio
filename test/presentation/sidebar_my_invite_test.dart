import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_auth_form_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_sidebar_invite_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('「我的邀请」已从侧边栏迁入云端通行证顶部，并同步展示粉丝数徽章', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: true, userId: '1', username: 'admin');

    await tester.binding.setSurfaceSize(const Size(600, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikerAccordionSidebar(
            rules: [
              HikerRule(id: 'r1', title: '测试规则', group: '影视', url: 'hiker://empty'),
            ],
            currentRule: null,
            onSelectRule: (_) {},
            onRefreshRules: () {},
            onOpenImport: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_nav_invite')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CloudAuthLoggedInView(
              auth: CloudAuthService.instance,
              onLoggedOut: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byKey(const ValueKey('cloud_auth_follower_badge')), findsOneWidget);
    final inviteBtn = find.byKey(const ValueKey('cloud_auth_my_invite_btn'));
    expect(inviteBtn, findsOneWidget);

    await tester.tap(inviteBtn);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CloudSidebarInvitePane), findsOneWidget);
  });

  testWidgets('CloudSidebarInvitePane 已登录有额度展示我的邀请码并支持生成，无额度展示清晰提示', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: true, username: 'tester');

    const richSummary = MyInviteSummaryInfo(
      registerMode: 'INVITE_OPTIONAL',
      lifetimeQuota: 5,
      usedInviteCount: 1,
      remainingInviteQuota: 4,
      effectiveStorageQuotaBytes: 1048576,
      defaultStorageEnabled: false,
      defaultStorageBytes: 0,
      inviteGrantBytes: 0,
      inviteRewardBytes: 1048576,
      rewardGrantedBytes: 53477376,
      codes: [
        InviteCodeEntry(
          id: 1,
          code: 'CVUG422P',
          adminIssued: false,
          maxUses: 50,
          usedCount: 41,
          grantStorageBytes: 0,
          inviterRewardBytes: 1048576,
          status: 1,
        ),
      ],
      records: [
        InviteRecordEntry(
          id: 10,
          code: 'CVUG422P',
          inviteeId: 88,
          inviteeUsername: 'pink9527',
          grantedStorageBytes: 0,
          inviterRewardBytes: 1048576,
        ),
      ],
    );

    var createdCalled = false;
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudSidebarInvitePane(
            fetchSummaryOverride: () async => richSummary,
            createInviteOverride: () async {
              createdCalled = true;
              return const InviteCodeEntry(
                id: 2,
                code: 'NEWCODE8',
                adminIssued: false,
                maxUses: 1,
                usedCount: 0,
                grantStorageBytes: 0,
                inviterRewardBytes: 1048576,
                status: 1,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('我的邀请码'), findsOneWidget);
    expect(find.text('4/5'), findsOneWidget);
    expect(find.text('51.00 MB'), findsOneWidget);
    expect(find.text('CVUG422P'), findsOneWidget);
    expect(find.text('41/50'), findsOneWidget);
    expect(find.text('pink9527'), findsOneWidget);
    expect(find.text('用码 CVUG422P'), findsOneWidget);
    expect(find.text('+1.00 MB'), findsOneWidget);

    await tester.tap(find.text('生成'));
    await tester.pumpAndSettle();
    expect(createdCalled, isTrue);

    // 窄屏 210px 验证：可用码置顶、零 "好友获 0 B"、长邮箱不遮挡右侧返奖、支持展开 >5 条
    const narrowSummary = MyInviteSummaryInfo(
      registerMode: 'INVITE_REQUIRED',
      lifetimeQuota: 5,
      usedInviteCount: 5,
      remainingInviteQuota: 0,
      inviteGrantBytes: 0,
      inviteRewardBytes: 1048576,
      inviteChildQuotaLifetime: 0,
      effectiveStorageQuotaBytes: 53477376,
      defaultStorageEnabled: false,
      defaultStorageBytes: 0,
      inviteRedeemed: true,
      rewardGrantedBytes: 53477376,
      codes: [
        InviteCodeEntry(id: 1, code: 'USED0001', adminIssued: false, maxUses: 1, usedCount: 1, grantStorageBytes: 0, status: 1),
        InviteCodeEntry(id: 2, code: 'DISABLED', adminIssued: false, maxUses: 1, usedCount: 0, grantStorageBytes: 0, status: 0),
        InviteCodeEntry(id: 3, code: 'AVAIL001', adminIssued: false, maxUses: 50, usedCount: 41, grantStorageBytes: 0, status: 1),
        InviteCodeEntry(id: 4, code: 'AVAIL002', adminIssued: false, maxUses: 10, usedCount: 9, grantStorageBytes: 0, status: 1),
        InviteCodeEntry(id: 5, code: 'AVAIL003', adminIssued: false, maxUses: 1, usedCount: 0, grantStorageBytes: 0, status: 1),
        InviteCodeEntry(id: 6, code: 'USED0002', adminIssued: false, maxUses: 1, usedCount: 1, grantStorageBytes: 0, status: 1),
      ],
      records: [
        InviteRecordEntry(
          id: 11,
          code: 'AVAIL001',
          inviteeId: 99,
          inviteeUsername: '2861098913@qq.com',
          grantedStorageBytes: 0,
          inviterRewardBytes: 1048576,
        ),
      ],
    );
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 210,
            height: 760,
            child: CloudSidebarInvitePane(
              key: const ValueKey('narrow'),
              fetchSummaryOverride: () async => narrowSummary,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('已发完'), findsOneWidget);
    expect(find.textContaining('好友获 0 B'), findsNothing);
    expect(find.text('每邀 1 位返奖 1.00 MB'), findsOneWidget);
    expect(find.text('可用 3/6'), findsOneWidget);
    expect(find.text('已用完'), findsWidgets);
    expect(tester.getTopLeft(find.text('AVAIL001')).dy, lessThan(tester.getTopLeft(find.text('USED0001')).dy));
    expect(find.text('2861098913@qq.com'), findsOneWidget);
    expect(find.text('+1.00 MB'), findsOneWidget);
    expect(find.text('DISABLED'), findsNothing);
    await tester.ensureVisible(find.text('展开全部 (6)'));
    await tester.tap(find.text('展开全部 (6)'));
    await tester.pumpAndSettle();
    expect(find.text('DISABLED'), findsOneWidget);
    expect(find.text('已停用'), findsOneWidget);

    const zeroSummary = MyInviteSummaryInfo(
      registerMode: 'INVITE_OPTIONAL',
      lifetimeQuota: 0,
      usedInviteCount: 0,
      remainingInviteQuota: 0,
      inviteGrantBytes: 0,
      effectiveStorageQuotaBytes: 0,
      defaultStorageEnabled: false,
      defaultStorageBytes: 0,
      inviteRedeemed: true,
      codes: [],
    );
    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudSidebarInvitePane(
            key: const ValueKey('zero'),
            fetchSummaryOverride: () async => zeroSummary,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前账号暂未开通个人发码额度'), findsOneWidget);
  });
}
