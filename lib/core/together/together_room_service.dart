import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../sync/sync_manager.dart';
import 'cloud_stomp_transport_adapter.dart';
import 'syncplay_transport_adapter.dart';
import 'together_bookmark_store.dart';
import 'together_invite_clipboard_parser.dart';
import 'together_models.dart';
import 'together_party_codec.dart';
import 'together_room_api.dart';
import 'together_room_persistent_helper.dart';
import 'together_room_snapshot_helper.dart';
import 'together_room_state_reducer.dart';
import 'together_stomp_client.dart';
import 'together_transport.dart';

export 'together_room_api.dart' show TogetherAuthSnapshot;
part 'together_room_ops_part.dart';
part 'together_room_sharing_ops_part.dart';

class TogetherRoomService extends ChangeNotifier {
  static final TogetherRoomService instance = TogetherRoomService._internal();

  final Dio? _customDio;
  final TogetherAuthSnapshot Function()? _authProvider;
  final TogetherRealtimeTransport Function()? _transportFactory;
  final SyncplayTransportFactory? _syncplayFactory;
  final TogetherBookmarkStore _bookmarkStore;

  late final TogetherRoomApiClient _api = TogetherRoomApiClient(
    dioProvider: () => _customDio ?? CloudAuthService.instance.dio,
    authProvider: _auth,
    headersProvider: _authProvider == null
        ? (method, path) =>
            CloudAuthService.instance.buildAuthorizedHeaders(method, path)
        : null,
  );
  final TogetherRoomStateModel _state = TogetherRoomStateModel();

  TogetherTransportAdapter? _activeAdapter;
  StreamSubscription<TogetherTransportEvent>? _adapterSub;
  Timer? _pollTimer;

  List<TogetherRoomInfo> _rooms = const [];
  List<TogetherRoomShareItem> _roomShares = const [];
  List<TogetherRoomBookmark> _bookmarks = const [];
  TogetherRelaySettings _relaySettings = const TogetherRelaySettings();
  bool _bookmarksLoaded = false;
  bool _autoRestoreAttempted = false;
  @visibleForTesting
  bool skipAutoRestoreForTesting = false;
  String _publishedShareId = '';

  TogetherActiveRuleMedia? _activeRuleMedia;
  TogetherTransportMode _transportMode = TogetherTransportMode.cloud;
  TogetherControlMode _controlMode = TogetherControlMode.hostOnly;
  String _activeEndpoint = '';
  bool _isHostOverride = false;
  bool _wsConnected = false;
  bool _followHost = true;
  bool _loading = false;
  bool _locatorResolving = false;
  String? _lastError;
  String _missingRuleName = '';
  String _locatorAttemptedMediaKey = '';

  TogetherRoomService._internal()
      : _customDio = null,
        _authProvider = null,
        _transportFactory = null,
        _syncplayFactory = null,
        _bookmarkStore = TogetherBookmarkStore(
          onChanged: () => SyncManager.instance.scheduleCloudAccountSync(urgent: true),
        );

  @visibleForTesting
  TogetherRoomService.forTesting({
    Dio? dio,
    TogetherAuthSnapshot Function()? authProvider,
    TogetherRealtimeTransport Function()? transportFactory,
    SyncplayTransportFactory? syncplayFactory,
    TogetherBookmarkStore? bookmarkStore,
  })  : _customDio = dio,
        _authProvider = authProvider,
        _transportFactory = transportFactory,
        _syncplayFactory = syncplayFactory,
        _bookmarkStore = bookmarkStore ?? TogetherBookmarkStore();

  List<TogetherRoomInfo> get rooms => _rooms;
  List<TogetherRoomShareItem> get roomShares => _roomShares;
  List<TogetherRoomBookmark> get bookmarks => _bookmarks;
  bool get isCurrentRoomShared => _publishedShareId.isNotEmpty;
  TogetherRelaySettings get relaySettings => _relaySettings;
  TogetherRoomInfo? get currentRoom => _state.currentRoom;
  List<TogetherMember> get members => _state.members;
  List<TogetherMediaItem> get queue => _state.queue;
  List<TogetherChatMessage> get chatMessages => _state.chatMessages;
  TogetherMediaItem? get currentMedia => _state.currentMedia;
  TogetherActiveRuleMedia? get activeRuleMedia => _activeRuleMedia;
  TogetherTransportMode get transportMode => _transportMode;
  TogetherControlMode get controlMode => _controlMode;

  int get syncedPositionMs => _state.syncedPositionMs;
  int get lastStateSyncAtMs => _state.lastStateSyncAtMs;
  bool get isPlaying => _state.isPlaying;
  int get mediaSeq => _state.mediaSeq;
  int get playbackSeq => _state.playbackSeq;
  int get chatSeq => _state.chatSeq;
  bool get wsConnected => _wsConnected;
  bool get followHost => _followHost;
  bool get loading => _loading;
  bool get locatorResolving => _locatorResolving;
  String? get lastError => _lastError;
  String? get closedNotice => _state.closedNotice;
  String get missingRuleName => _missingRuleName;

  bool get isInRoom => currentRoom != null && currentRoom!.roomId.isNotEmpty;
  bool isSelfChatMessage(TogetherChatMessage msg) {
    if (msg.id.startsWith('local_')) return true;
    final auth = _auth();
    return (auth.userId.isNotEmpty && msg.userId == auth.userId) ||
        (auth.nickname.isNotEmpty && msg.nickname == auth.nickname);
  }
  bool get isHost =>
      isInRoom &&
      (_isHostOverride ||
          (_auth().userId.isNotEmpty &&
              currentRoom!.ownerId == _auth().userId));
  bool get isMemberReadOnly => isInRoom && !isHost;

  TogetherAuthSnapshot _auth() {
    if (_authProvider != null) return _authProvider!();
    final svc = CloudAuthService.instance;
    return (
      baseUrl: svc.serverBaseUrl,
      token: svc.token ?? '',
      userId: svc.userId ?? '',
      nickname: (svc.username?.trim().isNotEmpty == true
          ? svc.username!.trim()
          : '匿名用户'),
      avatar: svc.profile.avatar ?? '',
      isLoggedIn: svc.isLoggedIn && (svc.token?.isNotEmpty == true),
    );
  }

  Future<void> ensureBookmarksLoaded({bool force = false}) async {
    if (!_bookmarksLoaded || force) {
      _bookmarksLoaded = true;
      _bookmarks = await _bookmarkStore.loadBookmarks();
      _relaySettings = await _bookmarkStore.loadRelaySettings();
      notifyListeners();
    }
    if (!_autoRestoreAttempted && !skipAutoRestoreForTesting && !isInRoom) {
      _autoRestoreAttempted = true;
      await _tryRestoreActiveSession();
    }
  }

  /// 云端同步合流后刷新本地固定房书签与中继设置，若尚未进房则按远端状态恢复聚会
  Future<void> reloadFromSync() async {
    _bookmarksLoaded = false;
    _autoRestoreAttempted = false;
    await ensureBookmarksLoaded(force: true);
  }

  Future<void> _tryRestoreActiveSession() async {
    final session = await _bookmarkStore.loadActiveSession();
    if (session == null || !session.isActive || isInRoom) return;
    if (session.transportMode == TogetherTransportMode.syncplay) {
      final matched = _bookmarks
          .where((b) =>
              (session.bookmarkId.isNotEmpty && b.bookmarkId == session.bookmarkId) ||
              (session.roomId.isNotEmpty && b.roomKey == session.roomId))
          .firstOrNull;
      if (matched != null) {
        await _enterPersistentBookmark(matched);
      }
      return;
    }
    final auth = _auth();
    if (auth.isLoggedIn && auth.userId.isNotEmpty && session.roomId.isNotEmpty) {
      final entered = await joinRoom(session.roomId);
      if (entered == null) {
        _lastError = null;
        await _bookmarkStore.clearActiveSession();
        notifyListeners();
      }
    }
  }

  void clearError() {
    if (_lastError == null &&
        _state.closedNotice == null &&
        _missingRuleName.isEmpty) return;
    _lastError = null;
    _state.closedNotice = null;
    _missingRuleName = '';
    notifyListeners();
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    await _resetRoomSession(notify: false);
    _rooms = const [];
    _roomShares = const [];
    _bookmarks = const [];
    _bookmarksLoaded = false;
    _autoRestoreAttempted = false;
    skipAutoRestoreForTesting = false;
    _publishedShareId = '';
    _activeRuleMedia = null;
  }

  void setFollowHost(bool value) {
    if (_followHost == value) return;
    _followHost = value;
    notifyListeners();
  }

  void updateActiveRuleMedia(TogetherActiveRuleMedia? media) {
    _activeRuleMedia = media;
    notifyListeners();
  }

  Future<List<TogetherRoomInfo>> listRooms() async {
    await ensureBookmarksLoaded();
    _loading = true;
    _lastError = null;
    notifyListeners();
    try {
      _rooms = await _api.listRooms();
      try {
        _roomShares = await _api.listRoomShares();
      } catch (_) {}
      return _rooms;
    } catch (e) {
      if (_auth().isLoggedIn) _lastError = _formatError(e);
      try {
        _roomShares = await _api.listRoomShares();
      } catch (_) {}
      return _rooms;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<TogetherRoomInfo?> _enterPersistentBookmark(TogetherRoomBookmark b) =>
      _runAsyncEntry(() async {
        await _resetRoomSession(notify: false);
        _state.currentRoom =
            TogetherRoomPersistentHelper.buildRoomInfoFromBookmark(b, _auth());
        _transportMode = TogetherTransportMode.syncplay;
        _controlMode = b.controlMode;
        _activeEndpoint = b.endpoint.isNotEmpty
            ? b.endpoint
            : _relaySettings.effectiveEndpoint;
        _isHostOverride = b.isHostOwner;
        _followHost = true;
        final res = await TogetherRoomPersistentHelper.connectBookmarkAdapter(
          bookmark: b,
          auth: _auth(),
          relaySettings: _relaySettings,
          factory: _syncplayFactory,
          bindAdapter: _bindAdapter,
        );
        await _bookmarkStore.saveActiveSession(TogetherActiveSession(
          roomId: b.roomKey,
          bookmarkId: b.bookmarkId,
          transportMode: TogetherTransportMode.syncplay,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ));
        return res.room;
      }, onErrorReset: true);

  Future<TogetherRoomInfo?> _runAsyncEntry(
    Future<TogetherRoomInfo?> Function() task, {
    bool onErrorReset = false,
  }) async {
    _loading = true;
    _lastError = null;
    _state.closedNotice = null;
    notifyListeners();
    try {
      return await task();
    } catch (e) {
      if (onErrorReset) await _resetRoomSession(notify: false);
      _lastError = _formatError(e);
      return null;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<TogetherRoomInfo?> _runCloudEntry({
    required String unauthMsg,
    required Future<TogetherRoomInfo?> Function(TogetherAuthSnapshot auth)
        request,
    bool refreshListAfter = false,
  }) async {
    final auth = _auth();
    if (!auth.isLoggedIn || auth.userId.isEmpty) {
      _fail(unauthMsg);
      return null;
    }
    return _runAsyncEntry(() async {
      final room = await request(auth);
      if (room == null || room.roomId.trim().isEmpty) {
        throw StateError('房间信息无效，无法进入房间');
      }
      await _enterCloudRoom(room);
      if (refreshListAfter) await listRooms();
      return room;
    });
  }

  Future<bool> _cloudHostPost(
      (String, Map<String, dynamic>) Function(String, String) buildReq) async {
    if (!isHost) return _fail('仅房主可执行此操作');
    if (_transportMode != TogetherTransportMode.cloud) {
      return _fail('固定私人房请直接从播放器推送上一集/下一集');
    }
    final req = buildReq(currentRoom!.roomId, _auth().userId);
    return _postHostAndRefresh(req.$1, req.$2);
  }

  Future<bool> _postHostAndRefresh(
      String path, Map<String, dynamic> body) async {
    try {
      await _api.postAction(path, body);
      await refreshRoomState();
      return true;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  Future<void> _enterCloudRoom(TogetherRoomInfo room) async {
    await _resetRoomSession(notify: false);
    _transportMode = TogetherTransportMode.cloud;
    _controlMode = TogetherControlMode.parse(room.controlPolicy);
    _activeEndpoint = '';
    _isHostOverride = false;
    _state.currentRoom = room;
    _state.currentMedia = room.currentTrack;
    _followHost = true;
    await refreshRoomState();
    final adapter = CloudStompTransportAdapter(
        api: _api, authProvider: _auth, transportFactory: _transportFactory);
    _bindAdapter(adapter);
    await adapter.connect(TogetherConnectParams(
        room: room,
        nickname: _auth().nickname,
        userId: _auth().userId,
        isHost: isHost));
    await _bookmarkStore.saveActiveSession(TogetherActiveSession(
      roomId: room.roomId,
      transportMode: TogetherTransportMode.cloud,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    ));
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500),
        (_) => unawaited(refreshRoomState()));
    notifyListeners();
  }

  void _bindAdapter(TogetherTransportAdapter adapter) {
    _adapterSub?.cancel();
    _activeAdapter = adapter;
    _adapterSub = adapter.events.listen((evt) {
      if (evt is TogetherConnectionChangedEvent) {
        _wsConnected = evt.connected;
        notifyListeners();
      } else if (evt is TogetherRawStompEvent) {
        handleStompEvent(evt.destination, evt.body);
      } else if (evt is TogetherTransportClosedEvent) {
        unawaited(_resetRoomSession(closedNotice: evt.reason, clearPersistedSession: true));
      } else if (evt is TogetherTransportNoticeEvent) {
        if (evt.isError) _lastError = evt.message;
        notifyListeners();
      } else {
        _state.applyTransportEvent(evt, DateTime.now().millisecondsSinceEpoch);
        if (evt is TogetherMediaSwitchedEvent &&
            isLocalRelayUrl(evt.media.playUrl)) {
          unawaited(tryResolveCurrentMediaViaRuleLocator());
        }
        notifyListeners();
      }
    });
  }

  Future<void> refreshRoomState() async {
    final room = currentRoom;
    if (room == null || _transportMode != TogetherTransportMode.cloud) return;
    try {
      final data = await _api.fetchRoomState(room.roomId);
      if (data != null) applyRoomStatePayload(data);
    } catch (_) {}
  }

  @visibleForTesting
  void applyRoomStatePayload(Map<String, dynamic> data) {
    _state.applyStatePayload(data, DateTime.now().millisecondsSinceEpoch);
    notifyListeners();
  }

  @visibleForTesting
  void handleStompEvent(String destination, Map<String, dynamic> msg) {
    if (_state.applyStompEvent(
        destination, msg, DateTime.now().millisecondsSinceEpoch)) {
      unawaited(_resetRoomSession(closedNotice: _state.closedNotice, clearPersistedSession: true));
      return;
    }
    notifyListeners();
  }

  Future<void> _resetRoomSession(
      {bool notify = true, String? closedNotice, bool clearPersistedSession = false}) async {
    _pollTimer?.cancel();
    _pollTimer = null;
    await _adapterSub?.cancel();
    _adapterSub = null;
    await _activeAdapter?.disconnect();
    _activeAdapter = null;
    _wsConnected = false;
    _isHostOverride = false;
    _publishedShareId = '';
    _locatorAttemptedMediaKey = '';
    _missingRuleName = '';
    _state.reset(closedReason: closedNotice);
    if (clearPersistedSession) {
      await _bookmarkStore.clearActiveSession();
    }
    if (notify) notifyListeners();
  }

  void _notify() => notifyListeners();

  bool _fail(String msg) {
    _lastError = msg;
    notifyListeners();
    return false;
  }

  String _formatError(Object err) {
    if (err is DioException) {
      final status = err.response?.statusCode;
      final body = err.response?.data;
      if (body is Map &&
          body['message'] != null &&
          '${body['message']}'.trim().isNotEmpty) return '${body['message']}';
      if (status == 401 || status == 403) return '请先登录云端账号或检查房间权限 ($status)';
      if (status == 404) return '房间服务接口未部署或不可达 (404)';
      return '网络请求失败，请检查网络连接';
    }
    return '$err'.replaceFirst('Bad state: ', '');
  }

  Map<String, dynamic> toSnapshotMap() => buildTogetherDslSnapshot(
        isInRoom: isInRoom,
        isHost: isHost,
        isMemberReadOnly: isMemberReadOnly,
        wsConnected: _wsConnected,
        followHost: _followHost,
        loading: _loading,
        room: currentRoom,
        state: _state,
        activeMedia: _activeRuleMedia,
        rooms: _rooms,
        roomShares: _roomShares,
        isCurrentRoomShared: isCurrentRoomShared,
        bookmarks: _bookmarks,
        relaySettings: _relaySettings,
        transportMode: _transportMode,
        controlMode: _controlMode,
        activeEndpoint: _activeEndpoint,
        lastError: _lastError,
        missingRuleName: _missingRuleName,
        canRetryRuleLocator: currentMedia?.ruleLocator?.isValid ?? false,
        locatorResolving: _locatorResolving,
      );
}
