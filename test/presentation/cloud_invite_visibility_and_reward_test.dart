import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_auth_form_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_sidebar_invite_pane.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions options) handler;

  _StubHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _okJson(dynamic data) => ResponseBody.fromString(
      jsonEncode({'code': '200', 'message': 'success', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CloudAuthService.instance.setSessionForTesting(loggedIn: false);
    CloudAuthService.instance.dioForTesting = Dio();
  });

  testWidgets('普通新用户 lifetimeQuota=0 时直接隐藏我的邀请码卡片，保留一次性补填入口', (tester) async {
    tester.view.physicalSize = const Size(340, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio();
    dio.httpClientAdapter = _StubHttpAdapter((options) {
      final path = options.uri.path;
      if (path.endsWith('/api/v1/iam/invites/me')) {
        return _okJson({
          'registerMode': 'INVITE_OPTIONAL',
          'lifetimeQuota': 0,
          'usedInviteCount': 0,
          'remainingInviteQuota': 0,
          'inviteGrantBytes': 1048576,
          'inviteRewardBytes': 1048576,
          'inviteRewardMaxCount': 0,
          'inviteChildQuotaLifetime': 0,
          'effectiveStorageQuotaBytes': 0,
          'defaultStorageEnabled': false,
          'defaultStorageBytes': 0,
          'inviteRedeemed': false,
          'rewardGrantedBytes': 0,
          'packageGrantedBytes': 0,
          'codes': const [],
          'records': const [],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _okJson({
          'usedBytes': 0,
          'quotaBytes': 0,
          'remainingBytes': 0,
          'quotaEnabled': true,
          'overQuota': false,
          'inviteRedeemed': false,
          'files': const [],
        });
      }
      return _okJson(null);
    });
    CloudAuthService.instance.dioForTesting = dio;
    CloudAuthService.instance.setSessionForTesting(
      token: 'plain-test-token',
      userId: '101',
      username: 'newbie',
      loggedIn: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CloudAuthLoggedInView(
              auth: CloudAuthService.instance,
              onLoggedOut: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('我的邀请码'), findsNothing);
    expect(find.text('输入邀请码激活云空间'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('特权发码用户 lifetimeQuota>0 时通行证页隐藏我的邀请码，侧边栏我的邀请面板展示双向1MB奖励、下游配额上限及返奖记录且340px无溢出', (tester) async {
    tester.view.physicalSize = const Size(340, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio();
    dio.httpClientAdapter = _StubHttpAdapter((options) {
      final path = options.uri.path;
      if (path.endsWith('/api/v1/iam/invites/me')) {
        return _okJson({
          'registerMode': 'INVITE_REQUIRED',
          'lifetimeQuota': 5,
          'usedInviteCount': 1,
          'remainingInviteQuota': 4,
          'inviteGrantBytes': 1048576,
          'inviteGrantDays': 30,
          'inviteRewardBytes': 1048576,
          'inviteRewardDays': 60,
          'inviteRewardMaxCount': 3,
          'inviteChildQuotaLifetime': 3,
          'effectiveStorageQuotaBytes': 2097152,
          'defaultStorageEnabled': false,
          'defaultStorageBytes': 0,
          'inviteRedeemed': true,
          'rewardGrantedBytes': 1048576,
          'packageGrantedBytes': 0,
          'codes': [
            {
              'id': 11,
              'code': 'L1CODE01',
              'adminIssued': false,
              'maxUses': 1,
              'usedCount': 1,
              'grantStorageBytes': 1048576,
              'inviterRewardBytes': 1048576,
              'grantInviteQuota': 3,
              'grantNextInviteQuota': 0,
              'status': 1,
            }
          ],
          'records': [
            {
              'id': 21,
              'code': 'L1CODE01',
              'inviteeId': 202,
              'inviteeUsername': 'bob',
              'grantedStorageBytes': 1048576,
              'inviterRewardBytes': 1048576,
            }
          ],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _okJson({
          'usedBytes': 0,
          'quotaBytes': 2097152,
          'remainingBytes': 2097152,
          'quotaEnabled': true,
          'overQuota': false,
          'inviteRedeemed': true,
          'files': const [],
        });
      }
      return _okJson(null);
    });
    CloudAuthService.instance.dioForTesting = dio;
    CloudAuthService.instance.setSessionForTesting(
      token: 'plain-test-token',
      userId: '102',
      username: 'promoter',
      loggedIn: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CloudAuthLoggedInView(
              auth: CloudAuthService.instance,
              onLoggedOut: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('我的邀请码'), findsNothing);
    expect(find.text('输入邀请码激活云空间'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: CloudSidebarInvitePane(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('我的邀请码'), findsOneWidget);
    expect(find.text('4/5'), findsOneWidget);
    expect(find.textContaining('好友获 1.00 MB（30 天） · 您返奖 1.00 MB（60 天）'), findsOneWidget);
    expect(find.text('返奖上限 3 次'), findsOneWidget);
    expect(find.text('被邀人可再发 3 码'), findsOneWidget);
    expect(find.text('L1CODE01'), findsOneWidget);
    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);
    expect(find.text('用码 L1CODE01'), findsOneWidget);
    expect(find.text('+1.00 MB'), findsOneWidget);
    expect(find.text('输入邀请码激活云空间'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('兼容线上 Jackson Long 字符串化 JSON 载荷（"1048576" / "0"）解析与隐藏策略', (tester) async {
    tester.view.physicalSize = const Size(340, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio();
    dio.httpClientAdapter = _StubHttpAdapter((options) {
      final path = options.uri.path;
      if (path.endsWith('/api/v1/iam/invites/me')) {
        return _okJson({
          'registerMode': 'INVITE_REQUIRED',
          'lifetimeQuota': 0,
          'usedInviteCount': '0',
          'remainingInviteQuota': '0',
          'inviteGrantBytes': '1048576',
          'inviteRewardBytes': '1048576',
          'inviteRewardMaxCount': 0,
          'inviteChildQuotaLifetime': 0,
          'effectiveStorageQuotaBytes': '1048576',
          'defaultStorageEnabled': false,
          'defaultStorageBytes': '0',
          'inviteRedeemed': true,
          'rewardGrantedBytes': '1048576',
          'packageGrantedBytes': '0',
          'codes': const [],
          'records': const [],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _okJson({
          'usedBytes': '0',
          'quotaBytes': '1048576',
          'remainingBytes': '1048576',
          'quotaEnabled': true,
          'overQuota': false,
          'inviteRedeemed': true,
          'files': const [],
        });
      }
      return _okJson(null);
    });
    CloudAuthService.instance.dioForTesting = dio;
    CloudAuthService.instance.setSessionForTesting(
      token: 'plain-test-token',
      userId: '103',
      username: 'live_str_user',
      loggedIn: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CloudAuthLoggedInView(
              auth: CloudAuthService.instance,
              onLoggedOut: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 B / 1.00 MB'), findsOneWidget);
    expect(find.text('含邀新返奖 1.00 MB'), findsOneWidget);
    expect(find.textContaining('我的邀请码'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
