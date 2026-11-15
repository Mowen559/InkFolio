import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _testRsaPublicKeyBase64 =
    'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCqGKukO1De7zhZj6+H0qtjTkVxwTCpvKe4eCZ0'
    'FPqri0cb2JZfXJ/DgYSF6vUpwmJG8wVQZKjeGcjDOL5UlsuusFncCzWBQ7RKNUSesmQRMSGkVb1'
    '/3j+skZ6UtW+5u09lHNsj6tQ51s1SPrCBkedbNf0Tp0GbMJDyR4e9T04ZZwIDAQAB';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Cloud Auth & Simplified SyncPage', () {
    test('encryptPasswordWithPublicKey produces base64 RSA ciphertext', () {
      final cipher = CloudAuthService.instance.encryptPasswordWithPublicKey(
        'DeepCloud@2026',
        _testRsaPublicKeyBase64,
      );
      expect(cipher, isNotEmpty);
      expect(cipher, isNot('DeepCloud@2026'));
    });

    testWidgets('SyncPage switches cleanly between 登录 and 注册 and checks password confirmation', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SyncPage(),
        ),
      );
      await tester.pump();

      expect(find.text('连接云端账号'), findsOneWidget);
      expect(find.text('端云协同与分流原则'), findsNothing);
      expect(find.text('登录'), findsWidgets);
      expect(find.text('注册'), findsOneWidget);
      expect(find.text('确认密码'), findsNothing);

      // Switch to 注册 mode
      await tester.tap(find.text('注册'));
      await tester.pumpAndSettle();

      expect(find.text('注册云端通行证'), findsOneWidget);
      expect(find.text('确认密码'), findsOneWidget);
      expect(find.text('立即注册'), findsOneWidget);

      // Toggle server address field
      await tester.tap(find.byTooltip('云端服务地址'));
      await tester.pumpAndSettle();
      expect(find.text('云端服务地址 (默认 ${CloudAuthService.defaultCloudServerUrl})'), findsOneWidget);

      // Enter mismatched passwords and tap 立即注册
      await tester.enterText(find.widgetWithText(TextField, '账号/用户名'), 'tester');
      await tester.enterText(find.widgetWithText(TextField, '密码'), 'pass1234');
      await tester.enterText(find.widgetWithText(TextField, '确认密码'), 'pass9999');
      await tester.tap(find.text('立即注册'));
      await tester.pumpAndSettle();

      expect(find.text('两次输入的密码不一致'), findsOneWidget);
    });
  });
}
