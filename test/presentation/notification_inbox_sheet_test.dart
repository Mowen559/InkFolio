import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/presentation/components/notification_inbox_sheet.dart';

void main() {
  tearDown(() => CloudAuthService.instance.setSessionForTesting(loggedIn: false));

  testWidgets('NotificationInboxSheet hides notification preferences button and toggles', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: false);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: NotificationInboxSheet()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('站内信通知'), findsOneWidget);
    expect(find.text('通知偏好'), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
  });
}
