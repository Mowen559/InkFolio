import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/core/together/together_stomp_client.dart';

class _FakeTransport implements TogetherRealtimeTransport {
  final StreamController<String> _incoming = StreamController<String>.broadcast();
  final List<String> sentFrames = [];
  bool closed = false;

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<void> connect(Uri uri) async {}

  @override
  void send(String frame) {
    sentFrames.add(frame);
    if (frame.startsWith('CONNECT\n')) {
      _incoming.add(encodeStompFrame('CONNECTED', headers: const {'version': '1.2'}));
    }
  }

  void pushServerMessage(String destination, Map<String, dynamic> payload) {
    _incoming.add(encodeStompFrame(
      'MESSAGE',
      headers: {'destination': destination, 'content-type': 'application/json'},
      body: jsonEncode(payload),
    ));
  }

  @override
  Future<void> close() async {
    closed = true;
    await _incoming.close();
  }
}

class _StubAdapter implements HttpClientAdapter {
  final FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _okJson(dynamic data) => ResponseBody.fromString(
      jsonEncode({'code': '200', 'message': 'ok', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json']
      },
    );

void main() {
  test('真实房间 REST 字段贯通创建、列表、加入、状态与邀请口令', () async {
    final adapter = _StubAdapter((request) {
      final room = {
        'id': 'room-123', 'name': '电影之夜', 'ownerId': 'host',
        'ownerNickname': '小云', 'roomType': 'VIDEO', 'status': 'ACTIVE',
      };
      if (request.path.endsWith('/create')) {
        expect(request.data['name'], '电影之夜');
        expect(request.data.containsKey('roomName'), isFalse);
        return _okJson(room);
      }
      if (request.path.endsWith('/list')) return _okJson([room]);
      if (request.path.endsWith('/join')) {
        expect(request.data['roomId'], 'room-123');
        return _okJson(room);
      }
      if (request.path.endsWith('/join-by-invite')) {
        expect(request.data['code'], 'DC-1234');
        return _okJson(room);
      }
      if (request.path.endsWith('/invite')) return _okJson({'code': 'DC-1234'});
      if (request.path.endsWith('/state')) {
        return _okJson({'room': room, 'memberCount': 2});
      }
      return _okJson(null);
    });
    final service = TogetherRoomService.forTesting(
      dio: Dio()..httpClientAdapter = adapter,
      transportFactory: () => _FakeTransport(),
      authProvider: () => (
        baseUrl: 'https://cloud.example.com', token: 'jwt', userId: 'host',
        nickname: '小云', avatar: '', isLoggedIn: true,
      ),
    );
    final created = await service.createRoom(roomName: '电影之夜', roomType: TogetherRoomType.video);
    expect(created?.roomId, 'room-123');
    expect(service.isInRoom, isTrue);
    expect(service.currentRoom?.roomName, '电影之夜');
    expect(service.currentRoom?.ownerName, '小云');
    expect(service.currentRoom?.memberCount, 2);
    final rooms = await service.listRooms();
    expect(rooms.single.toMap(), containsPair('roomId', 'room-123'));
    expect(rooms.single.roomName, '电影之夜');
    expect((await service.joinRoom(rooms.single.roomId))?.roomId, 'room-123');
    expect(await service.createInviteCode(), 'DC-1234');
    expect((await service.joinByInvite('dc-1234'))?.roomId, 'room-123');
    await service.resetForTesting();
  });

  test('房间接口业务错误和缺失 ID 不得报告加入成功', () async {
    var malformed = false;
    final dio = Dio()..httpClientAdapter = _StubAdapter((request) => malformed
        ? _okJson({'name': '无编号房间'})
        : ResponseBody.fromString(jsonEncode({'code': '500', 'message': '房间不存在'}), 200,
            headers: {Headers.contentTypeHeader: ['application/json']}));
    final service = TogetherRoomService.forTesting(
      dio: dio,
      authProvider: () => (
        baseUrl: 'https://cloud.example.com', token: 'jwt', userId: 'guest',
        nickname: '访客', avatar: '', isLoggedIn: true,
      ),
    );
    expect(await service.joinRoom('missing'), isNull);
    expect(service.lastError, contains('房间不存在'));
    malformed = true;
    expect(await service.joinRoom('missing'), isNull);
    expect(service.lastError, contains('房间信息无效'));
    expect(service.isInRoom, isFalse);
  });

  test('header 清洗剥离认证敏感头，本地代理地址拦截生效', () {
    final cleaned = sanitizeSharedHeaders({
      'Cookie': 'sid=secret',
      'Authorization': 'Bearer x',
      'Proxy-Authorization': 'Basic y',
      'X-Auth-Token': 'z',
      'Referer': 'https://pan.example.com/',
      'User-Agent': 'DeepCloud/1.0',
    });
    expect(cleaned, {'Referer': 'https://pan.example.com/', 'User-Agent': 'DeepCloud/1.0'});
    expect(isLocalRelayUrl('http://127.0.0.1:8080/proxy.m3u8'), isTrue);
    expect(isLocalRelayUrl('http://localhost:9001/stream.mp4'), isTrue);
    expect(isLocalRelayUrl('https://cdn.example.com/signed.mp4?expires=999'), isFalse);
  });

  test('TogetherStompClient 建连订阅房间主题并转发消息，聊天不扰动 mediaSeq', () async {
    final fakeTransport = _FakeTransport();
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((opt) {
      if (opt.path.endsWith('/create')) {
        return _okJson({
          'roomId': 'r_1',
          'roomName': '周末一起看',
          'ownerId': 'u_host',
          'ownerName': '房主A',
          'roomType': 'VIDEO',
          'controlPolicy': 'HOST_ONLY',
          'memberCount': 1,
          'maxMembers': 50,
          'status': 'ACTIVE',
        });
      }
      if (opt.path.endsWith('/list')) {
        return _okJson([]);
      }
      if (opt.path.endsWith('/state')) {
        return _okJson({
          'room': {
            'roomId': 'r_1',
            'roomName': '周末一起看',
            'ownerId': 'u_host',
            'ownerName': '房主A',
            'roomType': 'VIDEO',
            'controlPolicy': 'HOST_ONLY',
            'memberCount': 1,
          },
          'members': [
            {'userId': 'u_host', 'nickname': '房主A', 'isOwner': true, 'online': true},
          ],
          'queue': [],
          'chatMessages': [],
          'currentPosition': 0,
          'isPlaying': false,
          'mediaSeq': 1,
          'playbackSeq': 1,
        });
      }
      if (opt.path.endsWith('/switch-media')) {
        return _okJson(null);
      }
      return _okJson({});
    });

    final service = TogetherRoomService.forTesting(
      dio: dio,
      transportFactory: () => fakeTransport,
      authProvider: () => (
        baseUrl: 'https://cloud.example.com',
        token: 'jwt-1',
        userId: 'u_host',
        nickname: '房主A',
        avatar: '',
        isLoggedIn: true,
      ),
    );

    final room = await service.createRoom(roomName: '周末一起看', roomType: TogetherRoomType.video);
    expect(room?.roomId, 'r_1');
    expect(service.isHost, isTrue);
    expect(service.wsConnected, isTrue);
    expect(
      fakeTransport.sentFrames.where((f) => f.startsWith('SUBSCRIBE\n')).length,
      4,
    );

    final prevMediaSeq = service.mediaSeq;
    final prevPbSeq = service.playbackSeq;
    fakeTransport.pushServerMessage('/topic/room/r_1/chat', {
      'id': 'c1',
      'userId': 'u_guest',
      'nickname': '观众B',
      'content': '前排',
      'type': 'CHAT',
      'timestamp': '10:00',
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.chatMessages.length, 1);
    expect(service.chatSeq, 1);
    expect(service.mediaSeq, prevMediaSeq);
    expect(service.playbackSeq, prevPbSeq);

    // 房主拦截本地代理直链
    final blocked = await service.syncActiveMediaToRoom(
      override: const TogetherActiveRuleMedia(
        title: '本地代理片源',
        playUrl: 'http://127.0.0.1:8899/live.m3u8',
        mediaKind: 'VIDEO',
      ),
    );
    expect(blocked, isFalse);
    expect(service.lastError, contains('本地代理'));

    // 房主推送上游签名直链并剥离 Cookie
    final adapter = dio.httpClientAdapter as _StubAdapter;
    final sentCountBefore = adapter.requests.length;
    final synced = await service.syncActiveMediaToRoom(
      override: const TogetherActiveRuleMedia(
        title: '上游正片',
        playUrl: 'https://cdn.example.com/movie.mp4?sign=ok',
        mediaKind: 'VIDEO',
        headers: {'Cookie': 'secret=1', 'Referer': 'https://site.example/'},
      ),
    );
    expect(synced, isTrue);
    final switchReq = adapter.requests
        .skip(sentCountBefore)
        .firstWhere((r) => r.path.endsWith('/switch-media'));
    expect((switchReq.data['headers'] as Map).containsKey('Cookie'), isFalse);
    expect(switchReq.data['headers']['Referer'], 'https://site.example/');

    // 收到房间解散广播自动退出房间
    fakeTransport.pushServerMessage('/topic/room/r_1/playback', {
      'type': 'ROOM_CLOSED',
      'reason': '房主结束放映',
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.isInRoom, isFalse);
    expect(service.closedNotice, '房主结束放映');
  });

  test('非房主成员被严格阻止执行播控、切源或解散房间', () async {
    final fakeTransport = _FakeTransport();
    final adapter = _StubAdapter((opt) {
      if (opt.path.endsWith('/join-by-invite')) {
        return _okJson({
          'roomId': 'r_host_only',
          'roomName': '房主独占房',
          'ownerId': 'u_host',
          'ownerName': '房主',
          'roomType': 'AUDIO',
          'controlPolicy': 'HOST_ONLY',
          'memberCount': 2,
          'status': 'ACTIVE',
        });
      }
      return _okJson({
        'room': {
          'roomId': 'r_host_only',
          'roomName': '房主独占房',
          'ownerId': 'u_host',
          'ownerName': '房主',
          'roomType': 'AUDIO',
          'controlPolicy': 'HOST_ONLY',
          'memberCount': 2,
        },
        'members': [],
        'queue': [],
        'chatMessages': [],
        'currentPosition': 12000,
        'isPlaying': true,
      });
    });
    final dio = Dio()..httpClientAdapter = adapter;

    final memberService = TogetherRoomService.forTesting(
      dio: dio,
      transportFactory: () => fakeTransport,
      authProvider: () => (
        baseUrl: 'https://cloud.example.com',
        token: 'jwt-2',
        userId: 'u_guest',
        nickname: '听众B',
        avatar: '',
        isLoggedIn: true,
      ),
    );

    await memberService.joinByInvite('AB12CD');
    expect(memberService.isHost, isFalse);
    expect(memberService.isMemberReadOnly, isTrue);

    final countBefore = adapter.requests.length;
    expect(await memberService.hostPlayback(action: 'PAUSE'), isFalse);
    expect(await memberService.switchMediaPayload({'playUrl': 'https://cdn.example.com/a.mp3'}), isFalse);
    expect(await memberService.nextTrack(), isFalse);
    expect(await memberService.jumpToTrack('t1'), isFalse);
    expect(await memberService.closeRoom(), isFalse);
    expect(adapter.requests.length, countBefore);
    expect(memberService.lastError, contains('仅房主'));
  });

  test('TogetherRoomShareItem 兼容后端 Jackson 将 Long/int 序列化为 String 的返回并完成发布/拉取闭环', () async {
    final shareRecordJson = {
      'shareId': 'sh_str_1',
      'roomKey': 'r_1',
      'roomName': 'admin的一起听房',
      'roomType': 'AUDIO',
      'transportMode': 'SYNCPLAY',
      'controlPolicy': 'HOST_ONLY',
      'ownerId': 'u_host',
      'ownerNickname': 'admin',
      'mediaTitle': '测试歌曲',
      'ruleTitle': '皮卡丘音乐站',
      'inviteToken': 'DCPARTY1.TEST_TOKEN',
      'memberCount': '1',
      'maxMembers': '4',
      'updatedAt': '1765806510123',
    };
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((opt) {
      if (opt.path.endsWith('/create')) {
        return _okJson({
          'roomId': 'r_1',
          'roomName': 'admin的一起听房',
          'ownerId': 'u_host',
          'ownerName': 'admin',
          'roomType': 'AUDIO',
          'controlPolicy': 'HOST_ONLY',
          'memberCount': '1',
          'maxMembers': '4',
          'inviteCode': 'DCPARTY1.TEST_TOKEN',
          'status': 'ACTIVE',
        });
      }
      if (opt.path.endsWith('/state')) {
        return _okJson({
          'room': {
            'roomId': 'r_1',
            'roomName': 'admin的一起听房',
            'ownerId': 'u_host',
            'ownerName': 'admin',
            'roomType': 'AUDIO',
            'memberCount': '1',
            'maxMembers': '4',
            'inviteCode': 'DCPARTY1.TEST_TOKEN',
          },
          'members': [{'userId': 'u_host', 'nickname': 'admin', 'isOwner': true}],
          'queue': [],
          'chatMessages': [],
        });
      }
      if (opt.path.endsWith('/shares') && opt.method == 'POST') {
        return _okJson(shareRecordJson);
      }
      if (opt.path.endsWith('/shares') && opt.method == 'GET') {
        return _okJson([shareRecordJson]);
      }
      if (opt.path.endsWith('/list')) return _okJson([]);
      return _okJson({});
    });

    final service = TogetherRoomService.forTesting(
      dio: dio,
      transportFactory: () => _FakeTransport(),
      authProvider: () => (
        baseUrl: 'https://cloud.example.com',
        token: 'jwt-1',
        userId: 'u_host',
        nickname: 'admin',
        avatar: '',
        isLoggedIn: true,
      ),
    );

    await service.createRoom(roomName: 'admin的一起听房', roomType: TogetherRoomType.audio);
    final ok = await service.publishRoomShare();
    expect(ok, isTrue);
    expect(service.lastError, isNull);
    expect(service.isCurrentRoomShared, isTrue);
    expect(service.roomShares.single.updatedAt, 1765806510123);
    expect(service.roomShares.single.maxMembers, 4);
  });
}
