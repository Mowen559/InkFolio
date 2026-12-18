import 'dart:async';

import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_merger.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_snapshot_builder.dart';
import 'package:deepcloud_mobile/core/together/syncplay_client.dart';
import 'package:deepcloud_mobile/core/together/together_bookmark_store.dart';
import 'package:deepcloud_mobile/core/together/together_invite_clipboard_parser.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/core/together/together_transport.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemSyncplayTransport implements SyncplayTransport {
  final _roomCtrl = StreamController<SyncplayRoomEvent>.broadcast();
  final _stateCtrl = StreamController<SyncplayRemoteState>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<SyncplayChatMessage>.broadcast();
  final _rosterCtrl = StreamController<List<String>>.broadcast();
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
  Future<void> joinRoom({
    required String room,
    required String username,
  }) async {
    _name = username;
  }

  @override
  Future<void> setFile({
    required String name,
    double duration = 0,
    int size = 0,
  }) async {}

  @override
  Future<void> sendChat(String message) async {}

  @override
  Future<void> requestList() async {}

  @override
  Future<void> publish({
    required double positionSeconds,
    required bool paused,
    bool force = false,
  }) async {}

  @override
  Future<void> disconnect() async {
    await _roomCtrl.close();
    await _stateCtrl.close();
    await _errCtrl.close();
    await _chatCtrl.close();
    await _rosterCtrl.close();
  }
}

TogetherBookmarkStore _memStore(
  Map<String, String> backing, {
  VoidCallback? onChanged,
}) =>
    TogetherBookmarkStore(
      readVar: (k) async => backing[k],
      writeVar: (k, v) async => backing[k] = v,
      onChanged: onChanged,
    );

void main() {
  test('剪贴板口令严格校验：屏蔽纯数字验证码与英文单词，跳过本机导出及当前所在房间口令', () async {
    expect(TogetherInviteClipboardParser.extract('123456'), isNull);
    expect(TogetherInviteClipboardParser.extract('000000'), isNull);
    expect(TogetherInviteClipboardParser.extract('GitHub'), isNull);
    expect(TogetherInviteClipboardParser.extract('Python'), isNull);
    expect(TogetherInviteClipboardParser.extract('CHROME'), isNull);

    final bareMatch = TogetherInviteClipboardParser.extract('AB12CD');
    expect(bareMatch, isNotNull);
    expect(bareMatch!.inviteCode, 'AB12CD');

    final contextMatch =
        TogetherInviteClipboardParser.extract('一起听看房间口令：ab12cd，请复制加入');
    expect(contextMatch, isNotNull);
    expect(contextMatch!.inviteCode, 'ab12cd');

    RuleClipboardDetector.instance.resetHistory();
    RuleClipboardDetector.instance.markAsExported('AB12CD');
    expect(await RuleClipboardDetector.instance.detectText('AB12CD'), isNull);
  });

  testWidgets('DslActionIconButton 在 240px 窄侧栏渲染超长标题时不发生右侧溢出',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    addTearDown(() => FlutterError.onError = prevHandler);

    const longLabel = '推送播放 · ▶ SQ超品音质 FLAC 20.69MB · 来源：飞鸟轻音';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: DslActionIconButton(
              node: const DeepNodeDefinition(
                id: 'tr_host_sync_btn',
                type: 'ActionButton',
              ),
              props: const {
                'icon': 'play',
                'label': longLabel,
              },
              variant: 'primary',
              item: null,
              index: null,
              onTrigger: (_, {item, index, event}) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      errors.where((e) => e.exceptionAsString().contains('overflowed')),
      isEmpty,
    );
    expect(find.textContaining('推送播放'), findsOneWidget);
  });

  test('一起听看重进持久化恢复，仅显式离开房间时清除活跃会话', () async {
    final mem = <String, String>{};
    const testAuth = (
      baseUrl: 'https://example.com',
      token: 'tok-1',
      userId: 'u1',
      nickname: '测试房主',
      avatar: '',
      isLoggedIn: true,
    );
    final service1 = TogetherRoomService.forTesting(
      bookmarkStore: _memStore(mem),
      authProvider: () => testAuth,
      syncplayFactory: (host, port) => _MemSyncplayTransport(),
    );

    final created = await service1.createRoom(
      roomName: '莫问固定房',
      roomType: TogetherRoomType.audio,
      persistent: true,
    );
    expect(created, isNotNull);
    expect(service1.isInRoom, isTrue);

    final savedSession = await _memStore(mem).loadActiveSession();
    expect(savedSession, isNotNull);
    expect(savedSession!.isActive, isTrue);
    expect(savedSession.roomId, created!.roomId);

    // 模拟退出应用（仅销毁内存实例，不调用 leaveRoom）后重新启动
    final service2 = TogetherRoomService.forTesting(
      bookmarkStore: _memStore(mem),
      authProvider: () => testAuth,
      syncplayFactory: (host, port) => _MemSyncplayTransport(),
    );
    await service2.ensureBookmarksLoaded();
    expect(service2.isInRoom, isTrue);
    expect(service2.currentRoom?.roomId, created.roomId);

    // 显式离开后应清除持久化会话，再次冷启动保持在大厅
    await service2.leaveRoom();
    expect(service2.isInRoom, isFalse);
    final clearedSession = await _memStore(mem).loadActiveSession();
    expect(clearedSession?.isActive, isFalse);

    final service3 = TogetherRoomService.forTesting(
      bookmarkStore: _memStore(mem),
      authProvider: () => testAuth,
      syncplayFactory: (host, port) => _MemSyncplayTransport(),
    );
    await service3.ensureBookmarksLoaded();
    expect(service3.isInRoom, isFalse);
  });

  test('跨设备同步：exportTogetherMap 与 mergeTogetherPrefs 支持书签/中继/会话 LWW 合并且无回环',
      () async {
    final deviceAMem = <String, String>{};
    final storeA = _memStore(deviceAMem);
    await storeA.upsertBookmark(
      const TogetherRoomBookmark(
        bookmarkId: 'bm-1',
        roomKey: 'dcp_room_001',
        roomName: '莫问',
        isHostOwner: true,
        hostSecret: 'sec-1',
        pinned: true,
        updatedAtMs: 2000,
      ),
    );
    await storeA.saveRelaySettings(
      const TogetherRelaySettings(
        customEndpoint: 'tls://sync.example.com:8999',
        defaultControlMode: TogetherControlMode.coControl,
      ),
    );
    await storeA.saveActiveSession(
      const TogetherActiveSession(
        roomId: 'dcp_room_001',
        bookmarkId: 'bm-1',
        transportMode: TogetherTransportMode.syncplay,
        updatedAtMs: 2500,
      ),
    );

    final exported = await WebDavDomainSnapshotBuilder.exportTogetherMap(
      store: storeA,
    );

    var deviceBChanges = 0;
    final deviceBMem = <String, String>{};
    final storeB = _memStore(deviceBMem, onChanged: () => deviceBChanges++);

    final merged = await WebDavDomainMerger.mergeTogetherPrefs(
      exported,
      store: storeB,
      remoteUpdatedAt: 3000,
      localUpdatedAt: 1000,
    );
    expect(merged, isTrue);
    expect(deviceBChanges, 0); // 合并拉取不能反向触发同步回环

    final bBookmarks = await storeB.loadBookmarks();
    expect(bBookmarks.length, 1);
    expect(bBookmarks.first.roomName, '莫问');
    expect(bBookmarks.first.hostSecret, 'sec-1');

    final bRelay = await storeB.loadRelaySettings();
    expect(bRelay.customEndpoint, 'tls://sync.example.com:8999');
    expect(bRelay.defaultControlMode, TogetherControlMode.coControl);

    final bSession = await storeB.loadActiveSession();
    expect(bSession?.roomId, 'dcp_room_001');
    expect(bSession?.isActive, isTrue);

    // 验证 LWW：本地有更新的书签与会话时，旧的远端数据不得覆盖
    await storeB.upsertBookmark(
      const TogetherRoomBookmark(
        bookmarkId: 'bm-1',
        roomKey: 'dcp_room_001',
        roomName: '莫问·新名称',
        updatedAtMs: 5000,
      ),
    );
    await storeB.saveActiveSession(
      const TogetherActiveSession(
        cleared: true,
        updatedAtMs: 6000,
      ),
    );
    final staleMerged = await WebDavDomainMerger.mergeTogetherPrefs(
      exported,
      store: storeB,
      remoteUpdatedAt: 3000,
      localUpdatedAt: 6000,
    );
    expect(staleMerged, isFalse);
    expect((await storeB.loadBookmarks()).first.roomName, '莫问·新名称');
    expect((await storeB.loadActiveSession())?.cleared, isTrue);
  });
}
