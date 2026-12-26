import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/notification_inbox_service.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_checkin_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('sidebar checkin bar shows inbox button and unread dot', (tester) async {
    final mockDio = Dio();
    mockDio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': '200', 'data': {'unreadCount': 3}},
          ));
        },
      ),
    );
    CloudAuthService.instance.dioForTesting = mockDio;
    CloudAuthService.instance.setSessionForTesting(loggedIn: true, token: 'tok', userId: '42', username: 'Mowen559');
    NotificationInboxService.instance.setUnreadCountForTesting(3);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: HikerSidebarCheckinBar(compact: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sidebar_checkin_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_inbox_btn')), findsOneWidget);
    expect(find.byIcon(Icons.notifications_active_outlined), findsOneWidget);

    NotificationInboxService.instance.reset();
    await tester.pump();
    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
  });
}
