import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/presentation/components/player/together_party_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await TogetherRoomService.instance.resetForTesting();
  });

  testWidgets('TogetherPartyOverlay 展示成员只读徽章与 3 轨道房间聊天弹幕，房主发言带高亮标签', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: true, userId: 'u_guest', username: '成员A');
    final service = TogetherRoomService.instance;
    service.applyRoomStatePayload({
      'room': {
        'roomId': 'r_overlay',
        'roomName': '周末放映厅',
        'ownerId': 'u_host',
        'ownerName': '房主大大',
        'roomType': 'VIDEO',
        'controlPolicy': 'HOST_ONLY',
        'memberCount': 3,
      },
      'members': [],
      'queue': [],
      'chatMessages': [],
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Positioned.fill(child: TogetherPartyOverlay()),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('周末放映厅 · 3/4人 · 成员跟播 · 仅房主可操控'), findsOneWidget);
    expect(find.text('暂停跟播'), findsOneWidget);
    expect(find.byKey(const ValueKey('together_pill_leave_btn')), findsOneWidget);
    expect(find.text('发弹幕'), findsOneWidget);

    // 通过 STOMP 收到房主弹幕，顶部弹幕轨渲染出「房主」标签
    service.handleStompEvent('/topic/room/r_overlay/chat', {
      'id': 'msg_owner_1',
      'userId': 'u_host',
      'nickname': '房主大大',
      'content': '准备开始正片啦',
      'type': 'CHAT',
      'timestamp': '20:00',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('房主'), findsOneWidget);
    expect(find.text('房主大大: 准备开始正片啦'), findsOneWidget);
    expect(find.byKey(const ValueKey('together_live_chat_window')), findsOneWidget);
    expect(find.text('666'), findsOneWidget);

    // 直播消息窗支持一键收起与再展开
    await tester.tap(find.byKey(const ValueKey('together_live_chat_collapse_btn')));
    await tester.pump();
    expect(find.byKey(const ValueKey('together_live_chat_expand_pill')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('together_live_chat_expand_pill')));
    await tester.pump();
    expect(find.byKey(const ValueKey('together_live_chat_window')), findsOneWidget);
  });
}
