import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_sidebar_invite_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('侧边栏显示「我的邀请」导航并在点击时切换至邀请面板', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: false);
    var openedPassport = false;

    await tester.binding.setSurfaceSize(const Size(375, 812));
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
            onOpenCloudPassport: () => openedPassport = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final inviteNav = find.byKey(const ValueKey('sidebar_nav_invite'));
    expect(inviteNav, findsOneWidget);
    expect(find.text('我的邀请'), findsOneWidget);

    await tester.tap(inviteNav);
    await tester.pumpAndSettle();

    expect(find.text('登录后管理我的邀请码'), findsOneWidget);
    await tester.tap(find.text('前往登录'));
    await tester.pump();
    expect(openedPassport, isTrue);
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

    expect(find.textContaining('我的邀请码（剩余 4/5）'), findsOneWidget);
    expect(find.text('CVUG422P (41/50)'), findsOneWidget);
    expect(find.textContaining('pink9527 使用 CVUG422P'), findsOneWidget);

    await tester.tap(find.text('生成'));
    await tester.pumpAndSettle();
    expect(createdCalled, isTrue);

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
