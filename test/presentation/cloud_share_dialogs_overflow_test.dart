import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_auth_form_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_invite_redeem_card.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_drive_dialogs.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  testWidgets('手机窄屏下上传与安全设置弹窗无 RenderFlex 溢出且不在上传弹窗内冗余提醒', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                ElevatedButton(
                  onPressed: () {
                    CloudShareDriveDialogs.promptUploadOptions(
                      ctx,
                      title: '影视仓多源直连矩阵超长名称测试',
                    );
                  },
                  child: const Text('openUpload'),
                ),
                ElevatedButton(
                  onPressed: () {
                    CloudShareDriveDialogs.promptFileSettings(
                      ctx,
                      const CloudShareFileEntry(
                        id: 1,
                        fileType: 'NATIVE_RULE',
                        title: '影视仓多源直连矩阵',
                        initialShareCode: 'ABCD1234',
                        activeShareCode: 'ABCD1234',
                        shareUri: 'dccloud://ABCD1234',
                        passwordProtected: true,
                        expired: false,
                        rawSizeBytes: 1024,
                        billedSizeBytes: 512,
                        downloadCount: 0,
                        resetCount: 0,
                      ),
                    );
                  },
                  child: const Text('openSettings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('openUpload'));
    await tester.pumpAndSettle();

    expect(find.text('永久有效'), findsOneWidget);
    expect(find.textContaining('除非手动删除'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('openSettings'));
    await tester.pumpAndSettle();

    expect(find.text('保存设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机窄屏 340px 下 CloudAuthLoggedInView 卡片层级清晰且零溢出', (tester) async {
    tester.view.physicalSize = const Size(340, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: CloudAuthLoggedInView(
                  auth: CloudAuthService.instance,
                  onLoggedOut: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('规则云空间'), findsOneWidget);
    expect(find.text('管理空间'), findsOneWidget);
    expect(find.text('输入邀请码激活云空间'), findsOneWidget);
    expect(find.text('兑换'), findsOneWidget);
    expect(find.text('扫码授权设备'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('解析配额权益账本、过期时间与超限保护字段', () {
    final drive = CloudShareDriveSummary.fromJson({
      'usedBytes': 6 * 1024 * 1024,
      'quotaBytes': 5 * 1024 * 1024,
      'remainingBytes': 0,
      'quotaEnabled': true,
      'overQuota': true,
      'inviteRedeemed': true,
      'quotaExpireAt': '2026-12-31T23:59:59',
      'files': [],
    });
    expect(drive.overQuota, isTrue);
    expect(drive.inviteRedeemed, isTrue);
    expect(formatQuotaExpireText(drive.quotaExpireAt), '2026-12-31 23:59');

    final summary = MyInviteSummaryInfo.fromJson({
      'registerMode': 'INVITE_REQUIRED',
      'inviteRedeemed': true,
      'packageGrantedBytes': 20 * 1024 * 1024,
      'nearestExpireAt': '2026-12-15T12:00:00',
      'activeGrants': [
        {
          'id': 1,
          'sourceType': 'PACKAGE_ORDER',
          'sourceRef': 'ORD_1',
          'title': '30天扩容包',
          'grantBytes': 20 * 1024 * 1024,
          'expireAt': '2026-12-15T12:00:00',
        }
      ],
      'codes': [],
    });
    expect(summary.inviteRedeemed, isTrue);
    expect(summary.packageGrantedBytes, 20 * 1024 * 1024);
    expect(summary.activeGrants.single.title, '30天扩容包');
    expect(summary.lifetimeQuota, 0);
    expect(summary.inviteRewardBytes, 0);

    final rewardSummary = MyInviteSummaryInfo.fromJson({
      'registerMode': 'INVITE_OPTIONAL',
      'lifetimeQuota': 3,
      'usedInviteCount': 1,
      'remainingInviteQuota': 2,
      'inviteGrantBytes': 1048576,
      'inviteGrantDays': 30,
      'inviteRewardBytes': 1048576,
      'inviteRewardDays': 60,
      'inviteRewardMaxCount': 5,
      'inviteChildQuotaLifetime': 0,
      'rewardGrantedBytes': 1048576,
      'codes': [
        {
          'id': 2,
          'code': 'SHARE001',
          'adminIssued': false,
          'maxUses': 1,
          'usedCount': 1,
          'grantStorageBytes': 1048576,
          'inviterRewardBytes': 1048576,
          'grantInviteQuota': 0,
          'grantNextInviteQuota': 0,
          'status': 1,
        }
      ],
      'records': [
        {
          'id': 9,
          'code': 'SHARE001',
          'inviteeId': 102,
          'inviteeUsername': 'bob',
          'grantedStorageBytes': 1048576,
          'inviterRewardBytes': 1048576,
        }
      ],
    });
    expect(rewardSummary.inviteGrantBytes, 1048576);
    expect(rewardSummary.inviteRewardBytes, 1048576);
    expect(rewardSummary.inviteRewardMaxCount, 5);
    expect(rewardSummary.rewardGrantedBytes, 1048576);
    expect(rewardSummary.records.single.inviterRewardBytes, 1048576);
  });

  testWidgets('CloudInviteRedeemCard 空码提示正常且窄屏不溢出', (tester) async {
    tester.view.physicalSize = const Size(340, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: CloudInviteRedeemCard(onRedeemed: () async {}),
          ),
        ),
      ),
    );
    await tester.tap(find.text('兑换'));
    await tester.pump();
    expect(find.text('请先输入邀请码'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
