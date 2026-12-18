import 'dart:async';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/together/rule_locator_resolver.dart';
import 'package:deepcloud_mobile/core/together/syncplay_client.dart';
import 'package:deepcloud_mobile/core/together/together_bookmark_store.dart';
import 'package:deepcloud_mobile/core/together/together_dsl_bridge.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_party_codec.dart';
import 'package:deepcloud_mobile/core/together/together_playback_coordinator.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/core/together/together_transport.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MemSyncplayTransport implements SyncplayTransport {
  final _roomCtrl = StreamController<SyncplayRoomEvent>.broadcast();
  final _stateCtrl = StreamController<SyncplayRemoteState>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<SyncplayChatMessage>.broadcast();
  final _rosterCtrl = StreamController<List<String>>.broadcast();
  final List<String> sentChats = [];
  final List<({double positionSeconds, bool paused, bool force})> publishes =
      [];
  bool disconnected = false;
  String? _name;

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
  String? get assignedUsername => _name;

  @override
  Future<void> connect({required bool enableTls}) async {}

  @override
  Future<void> joinRoom(
      {required String room, required String username}) async {
    _name = username;
  }

  @override
  Future<void> setFile(
      {required String name, double duration = 0, int size = 0}) async {}

  @override
  Future<void> sendChat(String message) async => sentChats.add(message);

  @override
  Future<void> requestList() async {}

  @override
  Future<void> publish(
      {required double positionSeconds,
      required bool paused,
      bool force = false}) async {
    publishes
        .add((positionSeconds: positionSeconds, paused: paused, force: force));
  }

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

class _RejectAllHttpAdapter implements HttpClientAdapter {
  final List<String> paths = [];
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<List<int>>? reqStream, Future<void>? cancel) async {
    paths.add(options.path);
    return ResponseBody.fromString(
      '{"code":"200","data":{"id":"cloud-1","name":"大厅房","ownerId":"u1","ownerNickname":"小云","roomType":"AUDIO","status":"ACTIVE"}}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json']
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '.dart_tool/test_support_together_bookmarks',
    );
  });

  tearDown(() async {
    RuleLocatorResolver.debugResolveOverride = null;
    await AppDatabase.instance.putVar(kTogetherBookmarksStorageKey, '[]');
    await AppDatabase.instance.putVar(kTogetherRelaySettingsStorageKey, '');
  });

  test('TogetherBookmarkStore 存入 AppDatabase 后免疫清缓存与重启恢复', () async {
    final store = TogetherBookmarkStore();
    await store.upsertBookmark(const TogetherRoomBookmark(
      bookmarkId: 'dc_keep12345678',
      roomKey: 'dc_keep12345678',
      roomName: '周五晚固定小窝',
      roomType: TogetherRoomType.video,
      endpoint: 'syncplay.pl:8996',
      inviteToken: 'DCPARTY1.dummy',
      isHostOwner: true,
      updatedAtMs: 1000,
    ));
    await store.togglePinned('dc_keep12345678');
    await CacheManagerService.instance.clearAllCaches();

    final reloaded = await TogetherBookmarkStore().loadBookmarks();
    expect(reloaded, hasLength(1));
    expect(reloaded.first.roomName, '周五晚固定小窝');
    expect(reloaded.first.pinned, isTrue);

    await store.renameBookmark('dc_keep12345678', '双人放映室');
    expect((await store.loadBookmarks()).first.roomName, '双人放映室');
  });

  test('固定私人房零后端请求创建、统一口令自动分流以及退房后重聚恢复', () async {
    final httpAdapter = _RejectAllHttpAdapter();
    final createdTransports = <_MemSyncplayTransport>[];
    final memVars = <String, String>{};
    final store = TogetherBookmarkStore(
      readVar: (k) async => memVars[k],
      writeVar: (k, v) async => memVars[k] = v,
    );
    final service = TogetherRoomService.forTesting(
      dio: Dio()..httpClientAdapter = httpAdapter,
      authProvider: () => (
        baseUrl: 'https://example.com',
        token: '',
        userId: '',
        nickname: '测试房主',
        avatar: '',
        isLoggedIn: false,
      ),
      syncplayFactory: (h, p) {
        final t = _MemSyncplayTransport();
        createdTransports.add(t);
        return t;
      },
      bookmarkStore: store,
    );

    expect(
      await service.saveRelayEndpoint(
        '',
        defaultControl: TogetherControlMode.coControl,
      ),
      isTrue,
    );
    final room = await service.ensureDefaultRoomAndSync(
      preferredType: TogetherRoomType.video,
    );
    expect(room, isNotNull);
    expect(httpAdapter.paths, isEmpty, reason: '固定私人房建房零自家服务器请求');
    expect(isDcPartyInvite(room!.inviteCode!), isTrue);
    expect(service.isHost, isTrue);
    expect(service.bookmarks, hasLength(1));
    expect(service.bookmarks.single.controlMode, TogetherControlMode.coControl);

    service.updateActiveRuleMedia(const TogetherActiveRuleMedia(
      title: '晴天',
      artist: '周杰伦',
      playUrl: 'https://cdn.example.com/audio.mp3',
      mediaKind: 'AUDIO',
      positionMs: 10500,
      isPlaying: true,
    ));
    expect(await service.syncActiveMediaToRoom(), isTrue);
    expect(service.currentRoom?.roomId, room.roomId);
    expect(service.currentRoom?.roomType, TogetherRoomType.audio);
    expect(service.currentMedia?.mediaKind, 'AUDIO');
    expect(service.syncedPositionMs, 10500);
    expect(service.isPlaying, isTrue);
    expect(createdTransports.first.publishes.last,
        (positionSeconds: 10.5, paused: false, force: true));

    service.updateActiveRuleMedia(const TogetherActiveRuleMedia(
      title: '测试视频',
      artist: '测试系列',
      playUrl: 'https://cdn.example.com/video.m3u8',
      mediaKind: 'VIDEO',
      positionMs: 22000,
      isPlaying: false,
    ));
    expect(await service.syncActiveMediaToRoom(), isTrue);
    expect(service.currentRoom?.roomId, room.roomId);
    expect(service.currentRoom?.roomType, TogetherRoomType.video);
    expect(service.currentMedia?.mediaKind, 'VIDEO');
    expect(service.syncedPositionMs, 22000);
    expect(service.isPlaying, isFalse);
    expect(createdTransports.first.publishes.last,
        (positionSeconds: 22.0, paused: true, force: true));

    await service.leaveRoom();
    expect(service.isInRoom, isFalse);
    expect(createdTransports.first.disconnected, isTrue);
    expect(service.bookmarks, hasLength(1), reason: '退房后书签依然长期保留');

    // 通过同一个 joinByInvite 粘贴永久口令，自动走 Syncplay 重聚而不请求 cloud API
    final rejoined = await service.joinByInvite('一起听看房间口令：${room.inviteCode!}');
    expect(rejoined?.roomId, room.roomId);
    expect(httpAdapter.paths, isEmpty);
    expect(service.toSnapshotMap()['hasBookmarks'], isTrue);
    expect(service.toSnapshotMap()['transportMode'], 'SYNCPLAY');

    await service.leaveRoom();

    // 默认入口复用已有房间；邀请中的 VIDEO 只记录创建时媒体，不限制后续音频进入。
    final reused = await service.ensureDefaultRoomAndSync(
        preferredType: TogetherRoomType.audio);
    expect(reused?.roomId, room.roomId);
    expect(service.bookmarks, hasLength(1));
    expect(createdTransports, hasLength(3));
    await service.leaveRoom();
  });

  test('TogetherDslBridge 暴露中立书签快照且无未定义错误', () async {
    final snap =
        await TogetherDslBridge.executeHostQuery({'action': 'snapshot'});
    expect(snap['ok'], isTrue);
    expect(snap.containsKey('bookmarks'), isTrue);
    expect(snap.containsKey('transportMode'), isTrue);
    expect(snap.containsKey('effectiveEndpoint'), isTrue);
    expect(snap['defaultControlMode'], 'HOST_ONLY');
    expect(snap['defaultControlModeLabel'], '仅房主控播');
    expect(snap.containsKey('canRetryRuleLocator'), isTrue);
  });

  test('成员端 403 直链失败自动触发 RuleLocatorResolver 二阶段重解并对齐进度', () async {
    final replacedUrls = <String>[];
    final soughtPos = <Duration>[];
    final memVars = <String, String>{};
    final service = TogetherRoomService.forTesting(
      dio: Dio()..httpClientAdapter = _RejectAllHttpAdapter(),
      authProvider: () => (
        baseUrl: 'https://example.com',
        token: 'jwt',
        userId: 'member-1',
        nickname: '观众',
        avatar: '',
        isLoggedIn: true,
      ),
      bookmarkStore: TogetherBookmarkStore(
        readVar: (k) async => memVars[k],
        writeVar: (k, v) async => memVars[k] = v,
      ),
    );

    final coordinator =
        TogetherPlaybackCoordinator.forTesting(roomService: service);
    coordinator.ensureStarted();
    coordinator.registerVideoStage(
      isPlaying: () => true,
      currentPositionMs: () => 12000,
      seek: (pos) async => soughtPos.add(pos),
      play: () async {},
      pause: () async {},
      setRate: (_) async {},
      replaceInPlace: (media, pos) async {
        replacedUrls.add(media.playUrl ?? '');
        soughtPos.add(pos);
      },
    );

    // 模拟房主推送了绑签夸克直链 + RuleLocator
    service.applyRoomStatePayload({
      'room': {
        'id': 'r1',
        'name': '网盘剧场',
        'ownerId': 'host-1',
        'ownerNickname': '房主',
        'roomType': 'VIDEO'
      },
      'currentTrack': {
        'trackId': 'ep2',
        'title': '凡人修仙传 第2集',
        'playUrl': 'https://host-quark.example.com/expired-403.mp4',
        'mediaKind': 'VIDEO',
        'ruleTitle': '云深',
        'seriesTitle': '凡人修仙传',
        'episodeIndex': 1,
        'episodeTitle': '第2集',
        'ruleLocator': {
          'ruleId': 'yunshen',
          'ruleTitle': '云深',
          'seriesTitle': '凡人修仙传',
          'episodeIndex': 1,
          'episodeTitle': '第2集',
          'mediaKind': 'VIDEO',
        },
      },
      'currentPosition': 45000,
      'isPlaying': true,
      'mediaSeq': 1,
    });

    RuleLocatorResolver.debugResolveOverride = (locator) async {
      expect(locator.ruleTitle, '云深');
      expect(locator.seriesTitle, '凡人修仙传');
      return const RuleLocatorResult(
        status: RuleLocatorStatus.resolved,
        playUrl: 'https://member-quark.example.com/fresh-ok.mp4',
        headers: {'User-Agent': 'DeepCloud/1.0'},
        ruleName: '云深',
        message: '已通过本机《云深》自动接力播放',
      );
    };

    final ok =
        await coordinator.handleMemberPlaybackError('HTTP 403 Forbidden');
    expect(ok, isTrue);
    expect(replacedUrls,
        contains('https://member-quark.example.com/fresh-ok.mp4'));
    expect(service.lastError, contains('云深'));

    // 本机缺规则场景 -> 明确设置 missingRuleName
    RuleLocatorResolver.debugResolveOverride =
        (locator) async => const RuleLocatorResult(
              status: RuleLocatorStatus.missingRule,
              ruleName: '未知规则X',
              message: '本机未安装规则《未知规则X》，请前往规则仓库安装后点击重试接力',
            );
    final failOk =
        await service.tryResolveCurrentMediaViaRuleLocator(userTriggered: true);
    expect(failOk, isFalse);
    expect(service.missingRuleName, '未知规则X');
    await service.resetForTesting();
  });
}
