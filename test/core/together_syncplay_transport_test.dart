import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/together/syncplay_ack_tracker.dart';
import 'package:deepcloud_mobile/core/together/syncplay_client.dart';
import 'package:deepcloud_mobile/core/together/syncplay_transport_adapter.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_party_codec.dart';
import 'package:deepcloud_mobile/core/together/together_transport.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSyncplayTransport implements SyncplayTransport {
  final _roomCtrl = StreamController<SyncplayRoomEvent>.broadcast();
  final _stateCtrl = StreamController<SyncplayRemoteState>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<SyncplayChatMessage>.broadcast();
  final _rosterCtrl = StreamController<List<String>>.broadcast();

  final List<String> sentChats = [];
  final List<String> setFiles = [];
  final List<({double pos, bool paused, bool force})> publishes = [];
  bool tlsUsed = false;
  bool disconnected = false;
  String? overrideAssignedName;
  String? joinedRoom;

  @override
  Stream<SyncplayRoomEvent> get roomEvents => _roomCtrl.stream;
  @override
  Stream<SyncplayRemoteState> get stateEvents => _stateCtrl.stream;
  @override
  Stream<String> get errors => _errCtrl.stream;
  @override
  Stream<SyncplayChatMessage> get chatEvents => _chatCtrl.stream;
  @override
  Stream<List<String>> get rosterEvents => _rosterCtrl.stream;
  @override
  String? get assignedUsername => overrideAssignedName;

  @override
  Future<void> connect({required bool enableTls}) async {
    tlsUsed = enableTls;
  }

  @override
  Future<void> joinRoom(
      {required String room, required String username}) async {
    overrideAssignedName ??= username;
    joinedRoom = room;
  }

  @override
  Future<void> setFile(
      {required String name, double duration = 0, int size = 0}) async {
    setFiles.add(name);
  }

  @override
  Future<void> sendChat(String message) async {
    sentChats.add(message);
  }

  @override
  Future<void> requestList() async {}

  @override
  Future<void> publish(
      {required double positionSeconds,
      required bool paused,
      bool force = false}) async {
    publishes.add((pos: positionSeconds, paused: paused, force: force));
  }

  void emitChat(String username, String message) =>
      _chatCtrl.add(SyncplayChatMessage(username: username, message: message));

  void emitState(SyncplayRemoteState state) => _stateCtrl.add(state);

  @override
  Future<void> disconnect() async {
    disconnected = true;
    await _roomCtrl.close();
    await _stateCtrl.close();
    await _errCtrl.close();
    await _chatCtrl.close();
    await _rosterCtrl.close();
  }
}

void main() {
  test('SyncplayAckTracker 严格回执 ignoringOnTheFly.server 与 latencyCalculation',
      () {
    final tracker = SyncplayAckTracker();
    tracker.observe({
      'ignoringOnTheFly': {'server': 3},
      'ping': {'latencyCalculation': 1234.5},
    });
    expect(tracker.takeOutgoing(), {'server': 3});
    expect(tracker.takeOutgoing(), isNull);
    expect(tracker.takeLatencyCalculation(), 1234.5);
    expect(tracker.takeLatencyCalculation(), isNull);

    final state = buildSyncplayStatePayload(
      positionSeconds: 12.5,
      paused: false,
      doSeek: true,
      clientLatencyCalculation: 99.0,
      clientRtt: 0.05,
      ignoringOnTheFly: const {'server': 2},
      latencyCalculation: 88.0,
    );
    expect((state['ignoringOnTheFly'] as Map)['server'], 2);
    expect((state['ping'] as Map)['latencyCalculation'], 88.0);
    expect((state['playstate'] as Map)['doSeek'], true);
  });

  test('parseSyncPlayEndpoint 与官方 STARTTLS 节点校验', () {
    final official = parseSyncPlayEndpoint('syncplay.pl:8996');
    expect(official?.isOfficial, isTrue);
    final customV6 = parseSyncPlayEndpoint('[::1]:8999');
    expect(customV6?.host, '[::1]');
    expect(customV6?.port, 8999);
    expect(customV6?.isOfficial, isFalse);
    expect(parseSyncPlayEndpoint('invalid_host'), isNull);
  });

  test('DCPARTY1 高熵永久口令加解密、篡改拒绝及分片媒体重组保留 RuleLocator', () {
    final key = generatePersistentRoomKey();
    expect(key.length, greaterThanOrEqualTo(15));
    final secret = generateHostSecret();
    final fp = computeHostFingerprint(secret);

    final token = createDcPartyInvite(DcPartyInvite(
      endPoint: 'syncplay.pl:8996',
      roomKey: key,
      roomName: '周末追剧小窝',
      roomType: TogetherRoomType.video,
      controlMode: TogetherControlMode.coControl,
      ownerFingerprint: fp,
    ));
    expect(isDcPartyInvite(token), isTrue);
    final parsed = parseDcPartyInvite(token);
    expect(parsed, isNotNull);
    expect(parsed!.roomKey, key);
    expect(parsed.roomName, '周末追剧小窝');
    expect(parsed.controlMode, TogetherControlMode.coControl);
    expect(parsed.ownerFingerprint, fp);

    // 篡改一个字符即验签失败
    final tampered = token.substring(0, token.length - 2) +
        (token.endsWith('A') ? 'B' : 'A');
    expect(parseDcPartyInvite(tampered), isNull);

    final media = TogetherMediaItem(
      trackId: 'ep-3',
      title: '庆余年 第3集',
      playUrl: 'https://cdn.example.com/long/${'x' * 380}.m3u8',
      mediaKind: 'VIDEO',
      headers: const {
        'Cookie': 'secret=1',
        'Referer': 'https://vod.example.com'
      },
      ruleTitle: '疯狂影视',
      seriesTitle: '庆余年',
      episodeIndex: 2,
      episodeTitle: '第3集',
      ruleLocator: const RuleLocator(
        ruleId: 'crazy-vod',
        ruleTitle: '疯狂影视',
        seriesTitle: '庆余年',
        episodeIndex: 2,
        episodeTitle: '第3集',
      ),
    );
    final cmds = buildDcMediaCommands(media);
    expect(cmds.length, greaterThan(1));
    for (final c in cmds) {
      expect(('$dcControlPrefix$c').length,
          lessThanOrEqualTo(kDcChatMessageLimit));
    }

    final assembler = DcMediaAssembler();
    for (var i = 0; i < cmds.length - 1; i++) {
      expect(assembler.add(parseDcMediaCommand(cmds[i])!), isFalse);
    }
    expect(assembler.add(parseDcMediaCommand(cmds.last)!), isTrue);
    final restored = assembler.take();
    expect(restored?.playUrl, media.playUrl);
    expect(restored?.headers.containsKey('Cookie'), isFalse);
    expect(restored?.headers['Referer'], 'https://vod.example.com');
    expect(restored?.ruleLocator?.ruleId, 'crazy-vod');
    expect(restored?.ruleLocator?.seriesTitle, '庆余年');
  });

  test('SyncplayTransportAdapter 拦截路人伪造房主指令并在断连后释放资源', () async {
    late _FakeSyncplayTransport fake;
    final adapter = SyncplayTransportAdapter(
      transportFactory: (host, port) {
        fake = _FakeSyncplayTransport();
        return fake;
      },
    );
    final hostSecret = generateHostSecret();
    final fp = computeHostFingerprint(hostSecret);
    final events = <TogetherTransportEvent>[];
    final sub = adapter.events.listen(events.add);

    await adapter.connect(TogetherConnectParams(
      room: const TogetherRoomInfo(
          roomId: 'dc_testroom1234',
          roomName: '私人房',
          ownerId: 'u2',
          ownerName: '房主'),
      nickname: '观众甲',
      userId: 'u2',
      endpoint: 'syncplay.pl:8996',
      isHost: false,
      ownerFingerprint: fp,
      controlMode: TogetherControlMode.hostOnly,
    ));
    expect(fake.tlsUsed, isTrue);

    // 路人试图伪造房主或踢人 -> 被拦截
    fake.emitChat('路人乙', '${dcControlPrefix}host:wrong_fp:000000000000');
    fake.emitChat('路人乙', '${dcControlPrefix}kick:观众甲');
    final spoofCmds = buildDcMediaCommands(const TogetherMediaItem(
        trackId: 'bad', title: '恶意片', playUrl: 'https://evil.com/1.mp4'));
    for (final c in spoofCmds) {
      fake.emitChat('路人乙', '$dcControlPrefix$c');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.whereType<TogetherTransportClosedEvent>(), isEmpty);
    expect(events.whereType<TogetherMediaSwitchedEvent>(), isEmpty);

    // 真房主携带有效指纹 -> 放行
    final proof = createHostClaimProof(hostSecret, 'dc_testroom1234');
    fake.emitChat('真房主', '${dcControlPrefix}host:$proof');
    final realCmds = buildDcMediaCommands(const TogetherMediaItem(
        trackId: 'ok',
        title: '好剧',
        playUrl: 'https://cdn.example.com/ok.m3u8'));
    for (final c in realCmds) {
      fake.emitChat('真房主', '$dcControlPrefix$c');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.whereType<TogetherMediaSwitchedEvent>().single.media.title,
        '好剧');

    // HOST_ONLY 模式下忽略普通成员普通状态
    fake.emitState(const SyncplayRemoteState(
        positionSeconds: 99, paused: true, doSeek: false, setBy: '路人乙'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(events.whereType<TogetherStateSyncEvent>(), isEmpty);

    await sub.cancel();
    await adapter.disconnect();
    expect(fake.disconnected, isTrue);
  });

  test('Syncplay 房主有新成员加入时复用房间并补发当前媒体和播放状态', () async {
    late _FakeSyncplayTransport fake;
    final adapter = SyncplayTransportAdapter(
      transportFactory: (host, port) => fake = _FakeSyncplayTransport(),
    );
    final events = <TogetherTransportEvent>[];
    final sub = adapter.events.listen(events.add);
    const roomKey = 'dc_same_room_across_media';

    await adapter.connect(TogetherConnectParams(
      room: const TogetherRoomInfo(
          roomId: roomKey, roomName: '长期房间', ownerId: 'host', ownerName: '房主'),
      nickname: '房主',
      userId: 'host',
      endpoint: 'syncplay.pl:8996',
      isHost: true,
      hostSecret: generateHostSecret(),
    ));
    final media = const TogetherMediaItem(
      trackId: 'episode-2',
      title: '测试视频',
      playUrl: 'https://media.example/video.m3u8',
      mediaKind: 'VIDEO',
    );
    await adapter.switchMedia(media, positionMs: 43210, playing: true);
    await adapter.sendChat('房间消息');
    final command = '$dcControlPrefix${buildDcMediaCommands(media).first}';

    fake._roomCtrl.add(const SyncplayRoomEvent(
      kind: SyncplayRoomEventKind.userJoined,
      username: '新成员',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(fake.joinedRoom, roomKey);
    expect(fake.sentChats.where((message) => message == command), hasLength(2));
    expect(fake.sentChats, contains('房间消息'));
    expect(fake.setFiles, hasLength(1),
        reason: '媒体文件只切换一次，晚到成员状态由 Syncplay 继续转发');
    expect(fake.publishes.last, (pos: 43.21, paused: false, force: true));
    expect(adapter.isConnected, isTrue);
    expect(fake.disconnected, isFalse);
    expect(
      events
          .whereType<TogetherMembersUpdatedEvent>()
          .last
          .members
          .map((m) => m.nickname),
      containsAll(['房主', '新成员']),
    );
    expect(events.whereType<TogetherTransportClosedEvent>(), isEmpty);

    await sub.cancel();
    await adapter.disconnect();
  });

  test(
      'SyncplayClient STARTTLS 升级移交现有订阅，绝不抛出 Stream has already been listened to',
      () async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(() => server.close());

    final client = SyncplayClient(host: '127.0.0.1', port: server.port);
    addTearDown(() => client.disconnect());

    final serverHandled = Completer<void>();
    var sawClientHello = false;
    server.listen((socket) {
      var upgraded = false;
      socket.listen((bytes) {
        if (!upgraded) {
          final req = utf8.decode(bytes, allowMalformed: true);
          if (req.contains('"startTLS":"send"')) {
            upgraded = true;
            socket.write('{"TLS":{"startTLS":"true"}}\n');
          }
          return;
        }
        // TLS ClientHello 以 0x16 Handshake record 开头，证明已成功移交订阅进入 TLS 握手
        if (bytes.isNotEmpty && bytes.first == 0x16) {
          sawClientHello = true;
        }
        socket.destroy();
        if (!serverHandled.isCompleted) serverHandled.complete();
      });
    });

    Object? caught;
    try {
      await client.connect(enableTls: true);
    } catch (e) {
      caught = e;
    }
    await serverHandled.future;
    expect(sawClientHello, isTrue);
    expect(caught, isNotNull);
    expect('$caught', isNot(contains('Stream has already been listened to')));
  });

  test('SyncplayClient 收到 startTLS=false 时立即以显式状态异常失败', () async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(() => server.close());

    final client = SyncplayClient(host: '127.0.0.1', port: server.port);
    addTearDown(() => client.disconnect());

    server.listen((socket) {
      socket.listen((bytes) {
        if (utf8.decode(bytes).contains('"startTLS":"send"')) {
          socket.write('{"TLS":{"startTLS":"false"}}\n');
        }
      });
    });

    await expectLater(
      () => client.connect(enableTls: true),
      throwsA(isA<StateError>()
          .having((e) => e.message, 'message', contains('STARTTLS'))),
    );
  });

  test('SyncplayTransportAdapter 强制 4 人上限，第 5 位成员加房时主动提示满员并断连', () async {
    late _FakeSyncplayTransport fake;
    final adapter = SyncplayTransportAdapter(
      transportFactory: (host, port) {
        fake = _FakeSyncplayTransport()..overrideAssignedName = '路人5';
        return fake;
      },
    );
    final events = <TogetherTransportEvent>[];
    final sub = adapter.events.listen(events.add);

    await adapter.connect(const TogetherConnectParams(
      room: TogetherRoomInfo(
          roomId: 'dc_four_cap',
          roomName: '四人上限房',
          ownerId: 'u1',
          ownerName: '房主'),
      nickname: '路人5',
      userId: 'u5',
      endpoint: 'syncplay.pl:8996',
      isHost: false,
    ));

    fake._rosterCtrl.add(['房主', '友1', '友2', '友3', '路人5']);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
        events
            .whereType<TogetherTransportNoticeEvent>()
            .any((e) => e.message.contains('最多 4 人')),
        isTrue);
    expect(events.whereType<TogetherTransportClosedEvent>(), isNotEmpty);
    expect(fake.disconnected, isTrue);
    await sub.cancel();
  });

  test('SyncplayTransportAdapter 过滤自己发送被服务端回传的普通聊天消息', () async {
    late _FakeSyncplayTransport fake;
    final adapter = SyncplayTransportAdapter(
      transportFactory: (host, port) {
        fake = _FakeSyncplayTransport()..overrideAssignedName = 'admin';
        return fake;
      },
    );
    final chats = <TogetherChatReceivedEvent>[];
    final sub = adapter.events
        .where((e) => e is TogetherChatReceivedEvent)
        .cast<TogetherChatReceivedEvent>()
        .listen(chats.add);

    await adapter.connect(const TogetherConnectParams(
      room: TogetherRoomInfo(
          roomId: 'dc_echo',
          roomName: '去重测试房',
          ownerId: 'u1',
          ownerName: 'admin'),
      nickname: 'admin',
      userId: 'u1',
      endpoint: 'syncplay.pl:8996',
      isHost: true,
    ));

    fake.emitChat('admin', '哈哈哈');
    fake.emitChat('guest1', 'hello');
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(chats.map((e) => '${e.message.nickname}:${e.message.content}'),
        ['guest1:hello']);
    await sub.cancel();
    await adapter.disconnect();
  });
}
