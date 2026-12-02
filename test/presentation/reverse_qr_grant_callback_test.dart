import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_qr_grant_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_qr_grant_panel.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_qr_scanner_page.dart';

void main() {
  test('1. CloudAuthQrGrantHelper.parseGrantTicket 精准识别反向授权二维码并区分正向二维码', () {
    expect(CloudAuthQrGrantHelper.parseGrantTicket('deepcloud://qr-grant?ticket=t001'), 't001');
    expect(CloudAuthQrGrantHelper.parseGrantTicket('deepcloud://qr-login?ticket=t002'), isNull);
    expect(CloudAuthQrGrantHelper.parseGrantTicket('123456'), isNull);
  });

  testWidgets('2. 桌面端 CloudQrScannerPage 正常展示授权二维码并支持回调确认授权，无需手填配对码', (tester) async {
    var pollCount = 0;
    var confirmedTicket = '';
    var authorizedFired = false;

    await tester.pumpWidget(
      MaterialApp(
        home: CloudQrScannerPage(
          grantPanelOverride: CloudQrGrantPanel(
            createGrantFn: ({bool autoApprove = false}) async => const QrGrantCreateResult(
              ticket: 'grant-xyz',
              qrContent: 'deepcloud://qr-grant?ticket=grant-xyz',
              expiresIn: 180,
              autoApprove: false,
            ),
            fetchStatusFn: (ticket) async {
              pollCount++;
              if (pollCount >= 1) {
                return const QrGrantSponsorStatus(
                  status: 'CLAIMED',
                  expiresIn: 170,
                  deviceType: 'PHONE',
                  deviceName: 'Xiaomi 15',
                  clientIp: '36.139.1.2',
                  slotOccupied: false,
                );
              }
              return const QrGrantSponsorStatus(status: 'PENDING', expiresIn: 178, slotOccupied: false);
            },
            confirmFn: (ticket, {required bool replaceConfirmed}) async {
              confirmedTicket = ticket;
            },
            onAuthorized: () => authorizedFired = true,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 首屏立即可见真实二维码与自动放行开关
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.textContaining('二维码有效期'), findsOneWidget);

    // 2 秒轮询收到手机端扫码回调 -> 展示设备回调确认卡片
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    expect(find.text('收到新设备扫码回调，请确认登录'), findsOneWidget);
    expect(find.text('设备名称：Xiaomi 15'), findsOneWidget);
    expect(find.text('确认授权登录'), findsOneWidget);

    // 点击确认授权 -> 回调成功，全程零输入 6 位配对码
    await tester.tap(find.text('确认授权登录'));
    await tester.pump();

    expect(confirmedTicket, 'grant-xyz');
    expect(authorizedFired, isTrue);
    expect(find.textContaining('已通过回调确认授权'), findsOneWidget);
  });
}
