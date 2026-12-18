import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/core/together/together_room_state_reducer.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/player/together_party_overlay.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/pages/player/inline_player_bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    ActiveMediaCoordinator.instance.resetForTest();
    await TogetherRoomService.instance.resetForTesting();
  });

  test('TogetherRoomStateModel 过滤短窗内本人 optimistic local_ 聊天回显', () {
    final model = TogetherRoomStateModel();
    const t0 = 1700000000000;
    const localMsg = TogetherChatMessage(
      id: 'local_1700000000000000',
      userId: 'admin',
      nickname: 'admin',
      content: '哈哈哈',
      timestamp: '$t0',
    );
    expect(model.appendDedupedChatMessage(localMsg, t0), isTrue);
    expect(model.chatMessages.length, 1);

    // 同一发送者 3 秒内回传的服务端/Syncplay 消息应被去重
    const echoMsg = TogetherChatMessage(
      id: 'admin_1700000000250000',
      userId: 'admin',
      nickname: 'admin',
      content: '哈哈哈',
      timestamp: '${t0 + 250}',
    );
    expect(model.appendDedupedChatMessage(echoMsg, t0 + 250), isFalse);
    expect(model.chatMessages.length, 1);

    // 他人同文发言不应被误杀
    const peerMsg = TogetherChatMessage(
      id: 'peer_1700000000400000',
      userId: 'guest',
      nickname: 'guest',
      content: '哈哈哈',
    );
    expect(model.appendDedupedChatMessage(peerMsg, t0 + 400), isTrue);
    expect(model.chatMessages.length, 2);
  });

  testWidgets('TogetherPartyOverlay 不再把本人消息重复飞入弹幕轨，仅留聊天流', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: true,
      userId: 'admin',
      username: 'admin',
    );
    final service = TogetherRoomService.instance;
    service.applyRoomStatePayload({
      'room': {
        'roomId': 'r_echo_test',
        'roomName': 'LOFI音乐',
        'ownerId': 'admin',
        'ownerName': 'admin',
        'roomType': 'AUDIO',
        'controlPolicy': 'HOST_ONLY',
        'memberCount': 1,
      },
      'members': const [],
      'queue': const [],
      'chatMessages': const [],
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

    service.handleStompEvent('/topic/room/r_echo_test/chat', {
      'id': 'msg_self_1',
      'userId': 'admin',
      'nickname': 'admin',
      'content': '自己发的消息',
      'type': 'CHAT',
      'isOwner': true,
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 只会在 TogetherLiveChatWindow 渲染 1 次，不会另起顶部弹幕轨造成两条「主播 admin: 自己发的消息」
    expect(find.textContaining('自己发的消息', findRichText: true), findsOneWidget);
  });

  test('ActiveMediaCoordinator 异步抢占立即失效旧槽位并支持全屏交接重领', () async {
    final coord = ActiveMediaCoordinator.instance..resetForTest();
    var pausedOld = false;
    final token1 = coord.claimVideoSlot(onPause: () => pausedOld = true);
    expect(coord.isSlotActive(token1), isTrue);

    // 即使旧播放器仍在异步解析（未开始 playing），新槽位抢占仍应使其失效并触发暂停回调
    final token2 = coord.claimVideoSlot(onPause: () {});
    expect(pausedOld, isTrue);
    expect(coord.isSlotActive(token1), isFalse);
    expect(coord.isSlotActive(token2), isTrue);

    // 全屏退出交接重领不触发互相暂停，且新 token 恢复活跃控制权
    final token3 = coord.claimVideoSlot(onPause: () {}, isHandoff: true);
    expect(coord.isSlotActive(token2), isFalse);
    expect(coord.isSlotActive(token3), isTrue);

    final bridge = InlinePlayerBridge();
    var pauseCalls = 0;
    bridge.attach(
      onSwitchEpisode: (_, __, {episodes, title, sourceUrl, initialPosition}) {},
      onHandleBack: () => false,
      onPause: () => pauseCalls++,
    );
    bridge.pause();
    expect(pauseCalls, 1);
  });

  testWidgets('rule-yunshen DSL v3 网盘目录与首页在窄屏下精致渲染且零溢出', (tester) async {
    final jsonPath = File('../deepcloud-rules/rules/video/rule-yunshen/rule.json').existsSync()
        ? '../deepcloud-rules/rules/video/rule-yunshen/rule.json'
        : 'D:/deepcloud/deepcloud/deepcloud-rules/rules/video/rule-yunshen/rule.json';
    final rawPkg = jsonDecode(File(jsonPath).readAsStringSync()) as Map<String, dynamic>;
    final pkg = DeepAppPackage.fromJson(rawPkg);
    expect(pkg.isV3Contract, isTrue);

    final sharePage = pkg.pages['shareBrowser']!;
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: sharePage.root,
            route: const {
              'provider': 'quark',
              'title': '第1季 4K',
              'mediaTitle': '凡人修仙传',
              'url': 'https://pan.quark.cn/s/verylongsharetokenshouldneveroverflowlayout',
            },
            state: const {
              'sortLabel': '名称正序',
              'providerLabel': '夸克网盘',
              'entries': [
                {
                  'id': 'f1',
                  'name': '1080P 全集目录',
                  'isDir': true,
                  'icon': 'folder',
                  'iconColor': 'amber',
                  'subtitle': '文件夹 · 点击打开下级目录',
                  'trailing': '进入目录',
                },
                {
                  'id': 'f2',
                  'name': 'S01E01_2160P_HDR.mkv',
                  'isDir': false,
                  'icon': 'play',
                  'iconColor': 'blue',
                  'subtitle': '大小 2.45 GB · 点击直连解析播放',
                  'trailing': '2.45 GB',
                },
              ],
            },
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('夸克网盘'), findsOneWidget);
    expect(find.text('一键清洗剧集'), findsOneWidget);
    expect(find.text('1080P 全集目录'), findsOneWidget);
    expect(find.text('S01E01_2160P_HDR.mkv'), findsOneWidget);
    expect(find.text('2.45 GB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
