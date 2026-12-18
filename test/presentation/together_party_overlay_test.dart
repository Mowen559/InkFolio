import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/presentation/components/player/together_live_chat_window.dart';
import 'package:deepcloud_mobile/presentation/components/player/together_party_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await TogetherRoomService.instance.resetForTesting();
  });

  testWidgets('TogetherPartyOverlay 展示成员只读徽章与 3 轨道房间聊天弹幕，房主发言带高亮标签',
      (tester) async {
    CloudAuthService.instance.setSessionForTesting(
        loggedIn: true, userId: 'u_guest', username: '成员A');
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
    expect(
        find.byKey(const ValueKey('together_pill_leave_btn')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('together_live_chat_message_stream')),
        findsOneWidget);
    expect(
      tester
          .widget<SizedBox>(
              find.byKey(const ValueKey('together_live_chat_message_stream')))
          .child,
      isA<ShaderMask>(),
    );
    expect(find.byKey(const ValueKey('together_live_chat_window')),
        findsOneWidget);
    expect(find.text('666'), findsOneWidget);

    // 直播消息窗支持一键收起与再展开
    await tester
        .tap(find.byKey(const ValueKey('together_live_chat_collapse_btn')));
    await tester.pump();
    expect(find.byKey(const ValueKey('together_live_chat_expand_pill')),
        findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('together_live_chat_expand_pill')));
    await tester.pump();
    expect(find.byKey(const ValueKey('together_live_chat_window')),
        findsOneWidget);
  });

  testWidgets('视频成员在透明聊天栏中可跟播、退出并看到房间人数', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    CloudAuthService.instance.setSessionForTesting(
        loggedIn: true, userId: 'u_guest', username: '成员A');
    final service = TogetherRoomService.instance;
    _applyRoom(service, ownerId: 'u_host', memberCount: 3);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: TogetherPartyOverlay(
                  overDarkVideo: true,
                  showTopStatusPill: false,
                  controlsVisible: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('3/4'), findsOneWidget);
    expect(find.byKey(const ValueKey('together_live_follow_toggle_btn')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('together_live_leave_room_btn')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('together_live_invite_plus_btn')),
        findsNothing);
    expect(
        find.byKey(const ValueKey('together_live_chat_input')), findsNothing);
    expect(
      tester
          .getRect(find.byKey(const ValueKey('together_live_chat_window')))
          .bottom,
      closeTo(844 - 148, 1),
    );
  });

  testWidgets('视频房消息输入框位于播放器底栏且点击后获得焦点', (tester) async {
    var composerFocused = false;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    CloudAuthService.instance
        .setSessionForTesting(loggedIn: true, userId: 'u_host', username: '房主');
    _applyRoom(TogetherRoomService.instance, ownerId: 'u_host', memberCount: 1);
    expect(TogetherRoomService.instance.isInRoom, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              const Positioned.fill(
                child: TogetherPartyOverlay(
                  overDarkVideo: true,
                  showTopStatusPill: false,
                  controlsVisible: true,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _noop,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: TogetherLiveChatBottomComposer(
                      1280,
                      false,
                      onFocusChanged: (focused) => composerFocused = focused,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(TogetherRoomService.instance.isInRoom, isTrue);
    expect(find.byType(TogetherLiveChatBottomComposer), findsOneWidget);
    expect(find.byKey(const ValueKey('together_video_chat_bottom_composer')),
        findsOneWidget);
    final input = find.byKey(const ValueKey('together_live_chat_input'));
    expect(input, findsOneWidget);
    await tester.tap(input);
    await tester.pump();
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(composerFocused, isTrue);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(composerFocused, isFalse);
  });

  testWidgets('音频聊天窗竖屏避开底部控件，844x390 横屏仍停靠歌词区', (tester) async {
    CloudAuthService.instance
        .setSessionForTesting(loggedIn: true, userId: 'u_host', username: '房主');
    _applyRoom(TogetherRoomService.instance, ownerId: 'u_host', memberCount: 1);

    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                TogetherLiveChatWindow(
                  key: ValueKey('audio_chat_${size.width}'),
                  overDarkVideo: false,
                  onOpenInvite: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final window = find.byKey(const ValueKey('together_live_chat_window'));
      expect(window, findsOneWidget);
      expect(find.text('1/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('together_live_invite_plus_btn')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(window);
      if (size.width < 720) {
        expect(rect.right, closeTo(size.width - 12, 1));
        expect(rect.bottom, lessThan(size.height - 180));
      } else {
        expect(rect.right, closeTo(size.width - 16, 1));
        expect(rect.bottom, closeTo(size.height - 14, 1));
      }
    }
  });
}

void _noop() {}

void _applyRoom(
  TogetherRoomService service, {
  required String ownerId,
  required int memberCount,
}) {
  service.applyRoomStatePayload({
    'room': {
      'roomId': 'r_layout',
      'roomName': '一起看房间',
      'ownerId': ownerId,
      'ownerName': '房主',
      'roomType': 'VIDEO',
      'controlPolicy': 'HOST_ONLY',
      'memberCount': memberCount,
      'maxMembers': 4,
    },
    'members': [],
    'queue': [],
    'chatMessages': [],
  });
}
